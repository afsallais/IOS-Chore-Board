import Foundation

public struct BoardProblem: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}

/// What the app needs from a board, so previews and screenshots can run without Firebase.
public protocol BoardBackend: Sendable {
    func load(today: Day) async throws -> BoardState
    func setTrashDone(_ done: Bool, due: Day, person: Person) async throws
    func setKitchenDone(_ done: Bool, turn: KitchenTurn, config: HouseConfig) async throws
    func reassign(due: Day, to person: Person?) async throws
    /// Returns false when an alert was already pending.
    func sendTrashAlert(due: Day, onDuty: Person, reporter: Person?) async throws -> Bool
    func cancelAlert(id: String) async throws
    func extraWork(person: Int) async throws -> [ExtraWork]
    func addExtraWork(note: String, person: Person, day: Day) async throws
    func editExtraWork(id: String, note: String) async throws
    func removeExtraWork(id: String, person: Int) async throws
    func save(_ plan: SettingsPlan) async throws
    /// Sends "trash is full" alerts for `person` to this phone.
    func registerDevice(token: String, person: Person) async throws
    func unregisterDevice(token: String) async throws

    func shopping() async throws -> [ShoppingItem]
    /// Adds the item, or puts back its latest version. Also used to undo a removal.
    func save(_ items: [ShoppingItem]) async throws
    func remove(_ items: [ShoppingItem]) async throws
    func expenses() async throws -> [Expense]
    func save(_ expense: Expense) async throws
    func remove(_ expense: Expense) async throws
    /// Asks the alert sender to remind whoever owes this. Returns false if they were already reminded today.
    func remind(_ debt: Debt, config: HouseConfig, today: Day) async throws -> Bool
    func save(_ absence: Absence, config: HouseConfig) async throws
    func cancel(_ absence: Absence, config: HouseConfig) async throws
    /// Adds kitchen changes to dates already saved, for when they were saved without them.
    func add(_ kitchen: [Absence.KitchenChange], to absence: Absence) async throws
}

/// Reads and writes the same documents, with the same point rules, as the web dashboard.
public final class ChoreService: BoardBackend {
    private let db: Firestore
    public init(db: Firestore) { self.db = db }

    public func load(today: Day) async throws -> BoardState {
        async let config = db.get("settings/config")
        async let duties = db.list("duties")
        async let kitchen = db.list("kitchenDuties")
        async let overrides = db.list("dutyOverrides")
        async let board = db.list("leaderboard")
        async let alerts = pendingAlerts(due: today.dueSunday)
        async let away = absences()

        var state = BoardState()
        state.config = try await HouseConfig(fields: config?.fields ?? [:])
        state.trashDone = Self.completed(try await duties)
        let kitchenDocs = try await kitchen
        state.kitchenDone = Self.completed(kitchenDocs)
        state.kitchenAssigned = Self.assigned(kitchenDocs)
        for doc in try await overrides {
            if let day = Day(doc.id), let person = doc.fields["personIndex"]?.int { state.overrides[day] = person }
        }
        for doc in try await board {
            if let id = Int(doc.id) { state.scores[id] = Score(fields: doc.fields) }
        }
        state.pendingAlertID = try await alerts.first?.id
        state.absences = try await away
        return state
    }

    /// Just enough for the widget: this week, next week and the current kitchen turn.
    public func loadWeek(today: Day) async throws -> BoardState {
        let due = today.dueSunday
        async let config = db.get("settings/config")
        async let duty = db.get("duties/\(due)")
        async let this = db.get("dutyOverrides/\(due)")
        async let next = db.get("dutyOverrides/\(due + 7)")
        var state = BoardState()
        state.config = try await HouseConfig(fields: config?.fields ?? [:])
        state.trashDone = Self.completed([try await duty].compactMap { $0 })
        state.overrides[due] = try await this?.fields["personIndex"]?.int
        state.overrides[due + 7] = try await next?.fields["personIndex"]?.int
        if let turn = state.config.kitchenTurn(on: today) {
            let doc = [try await db.get("kitchenDuties/\(turn.due)")].compactMap { $0 }
            state.kitchenDone = Self.completed(doc)
            state.kitchenAssigned = Self.assigned(doc)
        }
        return state
    }

    private static func assigned(_ docs: [FSDocument]) -> [Day: Int] {
        Dictionary(uniqueKeysWithValues: docs.compactMap { d in d.fields["assignedGroupId"]?.int.flatMap { id in Day(d.id).map { ($0, id) } } })
    }

    private static func completed(_ docs: [FSDocument]) -> Set<Day> {
        Set(docs.compactMap { $0.fields["completed"]?.bool == true ? Day($0.id) : nil })
    }

    private func pendingAlerts(due: Day) async throws -> [FSDocument] {
        try await db.find("alerts", where: ["dueDate": .string(due.description), "status": .string("pending")], limit: 1)
    }

    // MARK: Duties

    /// +10 points when a week goes from open to done, −10 when it goes back.
    public func setTrashDone(_ done: Bool, due: Day, person: Person) async throws {
        let dutyPath = "duties/\(due)", boardPath = "leaderboard/\(person.id)"
        try await db.transaction { tx in
            let duty = try await tx.get(dutyPath)
            let board = try await tx.get(boardPath)?.fields ?? [:]
            // Someone else may have tapped first: never award or remove points twice.
            if (duty?.fields["completed"]?.bool == true) == done { return }

            var refs = board["awardedRefs"]?.array ?? []
            let award = FSValue.string("\(due)|assigned duty")
            var points = board.count("points"), duties = board.count("dutiesCompleted")
            if done {
                if !refs.contains(award) { points += 10; duties += 1; refs.append(award) }
            } else {
                points = max(0, points - 10)
                duties = max(0, duties - 1)
                if let at = refs.firstIndex(of: award) { refs.remove(at: at) }
            }

            var fields: [String: FSValue] = [
                "completed": .bool(done), "personIndex": .int(person.id), "personName": .string(person.name),
                "completedBy": .string(done ? person.name : ""),
            ]
            if !done { fields["completedAt"] = .null }
            tx.write(.set(dutyPath, fields, merge: true, serverTimes: done ? ["completedAt", "updatedAt"] : ["updatedAt"]))
            tx.write(.set(boardPath, [
                "name": .string(person.name), "points": .int(points), "dutiesCompleted": .int(duties),
                "extraDuties": .int(board.count("extraDuties")), "alertsHandled": .int(board.count("alertsHandled")),
                "achievements": board["achievements"]?.array.map(FSValue.array) ?? .array([]), "awardedRefs": .array(refs),
            ], merge: true, serverTimes: ["updatedAt"]))
        }
    }

    public func setKitchenDone(_ done: Bool, turn: KitchenTurn, config: HouseConfig) async throws {
        var fields: [String: FSValue] = [
            "completed": .bool(done), "groupId": .int(turn.group.id), "groupName": .string(turn.group.name),
            "members": .array(turn.group.members.map { .string(config.name(of: $0)) }),
        ]
        if !done { fields["completedAt"] = .null }
        try await db.commit([.set("kitchenDuties/\(turn.due)", fields, merge: true,
                                  serverTimes: done ? ["completedAt", "updatedAt"] : ["updatedAt"])])
    }

    /// Gives one week to `person`, or back to the rotation when nil.
    public func reassign(due: Day, to person: Person?) async throws {
        let path = "dutyOverrides/\(due)"
        guard let person else { return try await db.commit([.delete(path)]) }
        try await db.commit([.set(path, ["personIndex": .int(person.id), "personName": .string(person.name)],
                                  serverTimes: ["updatedAt"])])
    }

    // MARK: Alerts

    public func sendTrashAlert(due: Day, onDuty: Person, reporter: Person?) async throws -> Bool {
        guard try await pendingAlerts(due: due).isEmpty else { return false }
        try await db.commit([.set("alerts/\(Firestore.newID())", [
            "type": .string("trash_full"), "dueDate": .string(due.description),
            "dutyPersonIndex": .int(onDuty.id), "dutyPerson": .string(onDuty.name),
            "reportedByIndex": .int(reporter?.id ?? -1), "reportedBy": .string(reporter?.name ?? "A household member"),
            "status": .string("pending"),
        ], serverTimes: ["createdAt"])])
        return true
    }

    public func cancelAlert(id: String) async throws {
        try await db.commit([.update("alerts/\(id)", ["status": .string("cancelled")], serverTimes: ["cancelledAt"])])
    }

    // MARK: Extra work (+5 each)

    public func extraWork(person: Int) async throws -> [ExtraWork] {
        try await db.find("extraWork", where: ["personIndex": .int(person)]).map { doc in
            ExtraWork(id: doc.id, personID: person, note: doc.fields["note"]?.string ?? "",
                      date: doc.fields["date"]?.string ?? "", points: doc.fields.count("pointsAwarded"),
                      createdAt: doc.fields["createdAt"]?.date)
        }
        .sorted { ($0.date, $0.createdAt ?? .distantPast) > ($1.date, $1.createdAt ?? .distantPast) }
    }

    public func addExtraWork(note: String, person: Person, day: Day) async throws {
        let key = "\(day)_\(person.id)", boardPath = "leaderboard/\(person.id)"
        let workPath = "extraWork/\(Firestore.newID())"
        try await db.transaction { tx in
            let count = (try await tx.get("extraDuties/\(key)")?.fields.count("count") ?? 0) + 1
            let board = try await tx.get(boardPath)?.fields ?? [:]
            let refs = board["awardedRefs"]?.array ?? []
            let ref = FSValue.string("\(key)_\(count)|extra voluntary duty")
            if refs.contains(ref) { throw BoardProblem("This extra work already has its points. Refresh and try again.") }

            tx.write(.set("extraDuties/\(key)", [
                "personIndex": .int(person.id), "personName": .string(person.name),
                "date": .string(day.description), "count": .int(count),
            ], merge: true, serverTimes: ["updatedAt"]))
            tx.write(.set(boardPath, [
                "name": .string(person.name), "points": .int(board.count("points") + 5),
                "dutiesCompleted": .int(board.count("dutiesCompleted")), "extraDuties": .int(board.count("extraDuties") + 1),
                "alertsHandled": .int(board.count("alertsHandled")),
                "achievements": board["achievements"]?.array.map(FSValue.array) ?? .array([]), "awardedRefs": .array(refs + [ref]),
            ], merge: true, serverTimes: ["updatedAt"]))
            tx.write(.set(workPath, [
                "personIndex": .int(person.id), "personName": .string(person.name), "date": .string(day.description),
                "note": .string(note), "pointsAwarded": .int(5), "scoreRef": ref,
                "extraDutyEntryId": .string(key), "extraDutyNumber": .int(count),
            ], serverTimes: ["createdAt", "updatedAt"]))
        }
    }

    public func editExtraWork(id: String, note: String) async throws {
        try await db.commit([.update("extraWork/\(id)", ["note": .string(note)], serverTimes: ["updatedAt", "editedAt"])])
    }

    public func removeExtraWork(id: String, person: Int) async throws {
        try await db.transaction { tx in
            guard let work = try await tx.get("extraWork/\(id)")?.fields else {
                throw BoardProblem("This entry was already removed.")
            }
            let awarded = work.count("pointsAwarded")
            if awarded > 0 {
                let boardPath = "leaderboard/\(person)"
                let key = work["extraDutyEntryId"]?.string ?? "\(work["date"]?.string ?? "")_\(person)"
                let board = try await tx.get(boardPath)?.fields ?? [:]
                let extra = try await tx.get("extraDuties/\(key)")
                var refs = board["awardedRefs"]?.array ?? []
                if let ref = work["scoreRef"], let at = refs.firstIndex(of: ref) { refs.remove(at: at) }
                tx.write(.set(boardPath, [
                    "points": .int(max(0, board.count("points") - awarded)),
                    "extraDuties": .int(max(0, board.count("extraDuties") - 1)), "awardedRefs": .array(refs),
                ], merge: true, serverTimes: ["updatedAt"]))
                if let extra {
                    let left = max(0, extra.fields.count("count") - 1)
                    tx.write(left == 0 ? .delete("extraDuties/\(key)")
                             : .set("extraDuties/\(key)", ["count": .int(left)], merge: true, serverTimes: ["updatedAt"]))
                }
            }
            tx.write(.delete("extraWork/\(id)"))
        }
    }

    // MARK: Shopping

    public func shopping() async throws -> [ShoppingItem] {
        try await db.list("shopping").map { d in
            ShoppingItem(id: d.id, name: d.fields["name"]?.string ?? "", bought: d.fields["bought"]?.bool ?? false,
                         addedBy: d.fields["addedBy"]?.int ?? -1, createdAt: d.fields["createdAt"]?.date ?? .distantPast)
        }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    public func save(_ items: [ShoppingItem]) async throws {
        try await db.commit(items.map {
            .set("shopping/\($0.id)", ["name": .string($0.name), "bought": .bool($0.bought), "addedBy": .int($0.addedBy),
                                       "createdAt": .timestamp($0.createdAt)], serverTimes: ["updatedAt"])
        })
    }

    public func remove(_ items: [ShoppingItem]) async throws {
        try await db.commit(items.map { .delete("shopping/\($0.id)") })
    }

    // MARK: Shared costs

    public func expenses() async throws -> [Expense] {
        try await db.list("expenses").compactMap { d in
            guard let cents = d.fields["cents"]?.int, cents > 0, let paidBy = d.fields["paidBy"]?.int,
                  let date = d.fields["date"]?.string.flatMap(Day.init(_:)) else { return nil }
            return Expense(id: d.id, title: d.fields["title"]?.string ?? "", cents: cents, paidBy: paidBy,
                           sharedBy: d.fields["sharedBy"]?.array?.compactMap(\.int) ?? [], date: date,
                           isPayment: d.fields["isPayment"]?.bool ?? false, createdAt: d.fields["createdAt"]?.date ?? .distantPast)
        }.sorted { ($0.date, $0.createdAt, $0.id) > ($1.date, $1.createdAt, $1.id) }
    }

    public func save(_ e: Expense) async throws {
        try await db.commit([.set("expenses/\(e.id)", [
            "title": .string(e.title), "cents": .int(e.cents), "currency": .string("EUR"), "paidBy": .int(e.paidBy),
            "sharedBy": .array(e.sharedBy.map(FSValue.int)), "date": .string(e.date.description),
            "isPayment": .bool(e.isPayment), "createdAt": .timestamp(e.createdAt),
        ], serverTimes: ["updatedAt"])])
    }

    public func remove(_ expense: Expense) async throws {
        try await db.commit([.delete("expenses/\(expense.id)")])
    }

    public func remind(_ debt: Debt, config: HouseConfig, today: Day) async throws -> Bool {
        // One document per pair per day keeps reminders from turning into nagging.
        let path = "nudges/cost_\(debt.from)_\(debt.to)_\(today)"
        var sent = false
        try await db.transaction { tx in
            sent = try await tx.get(path) == nil
            guard sent else { return }
            tx.write(.set(path, [
                "type": .string("cost_reminder"), "status": .string("pending"), "cents": .int(debt.cents),
                "toIndex": .int(debt.from), "toName": .string(config.name(of: debt.from)),
                "fromIndex": .int(debt.to), "fromName": .string(config.name(of: debt.to)),
            ], serverTimes: ["createdAt"]))
        }
        return sent
    }

    // MARK: Away

    private func absences() async throws -> [Absence] {
        do {
            return try await db.list("absences").compactMap { d in
                guard let person = d.fields["personIndex"]?.int, let from = d.fields["from"]?.string.flatMap(Day.init(_:)),
                      let to = d.fields["to"]?.string.flatMap(Day.init(_:)) else { return nil }
                let changes = (d.fields["changes"]?.array ?? []).compactMap { item -> Absence.Change? in
                    guard let c = item.map, let due = c["due"]?.string.flatMap(Day.init(_:)), let to = c["to"]?.int else { return nil }
                    return .init(due: due, to: to, before: c["before"]?.int)
                }
                let kitchen = (d.fields["kitchenChanges"]?.array ?? []).compactMap { item -> Absence.KitchenChange? in
                    guard let c = item.map, let due = c["due"]?.string.flatMap(Day.init(_:)), let to = c["to"]?.int else { return nil }
                    return .init(due: due, to: to, before: c["before"]?.int, partner: c["partner"]?.string.flatMap(Day.init(_:)))
                }
                return Absence(id: d.id, personID: person, from: from, to: to, changes: changes, kitchenChanges: kitchen)
            }.sorted { ($0.from, $0.id) < ($1.from, $1.id) }
        } catch let error as FirebaseError where error.code == 403 {
            return []       // the Firebase rules don't allow this yet; the board itself must still load
        }
    }

    private func override(_ due: Day, _ person: Int, _ config: HouseConfig) -> FSWrite {
        .set("dutyOverrides/\(due)", ["personIndex": .int(person), "personName": .string(config.name(of: person))], serverTimes: ["updatedAt"])
    }

    private func assign(_ due: Day, _ group: Int?) -> FSWrite {
        .set("kitchenDuties/\(due)", ["assignedGroupId": group.map(FSValue.int) ?? .null], merge: true, serverTimes: ["updatedAt"])
    }

    private static func encode(_ changes: [Absence.KitchenChange]) -> [FSValue] {
        changes.map { c in
            let partner: FSValue = c.partner.map { .string($0.description) } ?? .null
            return .map(["due": .string(c.due.description), "to": .int(c.to), "before": c.before.map(FSValue.int) ?? .null, "partner": partner])
        }
    }

    public func add(_ kitchen: [Absence.KitchenChange], to a: Absence) async throws {
        try await db.commit([.set("absences/\(a.id)", ["kitchenChanges": .array(Self.encode(a.kitchenChanges + kitchen))], merge: true)]
                            + kitchen.map { assign($0.due, $0.to) })
    }

    public func save(_ a: Absence, config: HouseConfig) async throws {
        let changes: [FSValue] = a.changes.map { c in
            .map(["due": .string(c.due.description), "to": .int(c.to), "before": c.before.map(FSValue.int) ?? .null])
        }
        let kitchen = Self.encode(a.kitchenChanges)
        let fields: [String: FSValue] = [
            "personIndex": .int(a.personID), "personName": .string(config.name(of: a.personID)),
            "from": .string(a.from.description), "to": .string(a.to.description),
            "changes": .array(changes), "kitchenChanges": .array(kitchen),
        ]
        var writes: [FSWrite] = [.set("absences/\(a.id)", fields, serverTimes: ["createdAt"])]
        writes += a.changes.map { override($0.due, $0.to, config) }
        writes += a.kitchenChanges.map { assign($0.due, $0.to) }
        try await db.commit(writes)
    }

    /// Puts swapped weeks back, except swaps where a week is already done or was changed again since.
    public func cancel(_ a: Absence, config: HouseConfig) async throws {
        try await db.transaction { tx in
            // Weeks were swapped in pairs; undoing only one half would be unfair to someone.
            for at in stride(from: 0, to: a.changes.count - 1, by: 2) {
                let pair = a.changes[at...(at + 1)]
                var untouched = true
                for change in pair {
                    let current = try await tx.get("dutyOverrides/\(change.due)")?.fields["personIndex"]?.int
                    let done = try await tx.get("duties/\(change.due)")?.fields["completed"]?.bool == true
                    if current != change.to || done { untouched = false }
                }
                guard untouched else { continue }
                for change in pair {
                    tx.write(change.before.map { override(change.due, $0, config) } ?? .delete("dutyOverrides/\(change.due)"))
                }
            }
            // Kitchen swaps go back together; a turn with no cleaning goes back alone.
            var kitchen = a.kitchenChanges
            while let change = kitchen.first {
                let group = kitchen.filter { $0.due == change.due || $0.due == change.partner }
                kitchen.removeAll { group.contains($0) }
                var untouched = true
                for c in group {
                    let doc = try await tx.get("kitchenDuties/\(c.due)")?.fields
                    if doc?["assignedGroupId"]?.int != c.to || doc?["completed"]?.bool == true { untouched = false }
                }
                if untouched { for c in group { tx.write(assign(c.due, c.before)) } }
            }
            tx.write(.delete("absences/\(a.id)"))
        }
    }

    // MARK: Push

    /// Same document the web app writes, so the existing alert sender finds it.
    public func registerDevice(token: String, person: Person) async throws {
        try await db.commit([.set("devices/\(token)", [
            "token": .string(token), "personIndex": .int(person.id), "personName": .string(person.name),
            "platform": .string("ios-app"),
        ], merge: true, serverTimes: ["updatedAt"])])
    }

    public func unregisterDevice(token: String) async throws {
        try await db.commit([.delete("devices/\(token)")])
    }

    // MARK: Settings

    public func save(_ plan: SettingsPlan) async throws {
        let c = plan.config
        var writes: [FSWrite] = [.set("settings/config", [
            "names": .array(c.people.map { .string($0.name) }), "ids": .array(c.people.map { .int($0.id) }),
            "nextId": .int(c.nextPersonID), "startDate": .string(c.trashStart.description),
            "kitchen": .map([
                "intervalWeeks": .int(c.kitchenIntervalWeeks), "startDate": .string(c.kitchenStart.description),
                "groups": .array(c.groups.map {
                    .map(["id": .int($0.id), "name": .string($0.name), "members": .array($0.members.map(FSValue.int))])
                }),
                "nextGroupId": .int(c.nextGroupID),
            ]),
            "updatedAt": .string(Timestamps.string(from: Date())),
        ], merge: true)]
        if let keep = plan.keepOnDuty {
            writes.append(.set("dutyOverrides/\(keep.due)", ["personIndex": .int(keep.person.id), "personName": .string(keep.person.name)],
                               serverTimes: ["updatedAt"]))
        }
        try await db.commit(writes)
    }
}
