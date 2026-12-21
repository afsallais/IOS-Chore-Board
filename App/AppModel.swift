import SwiftUI
import WidgetKit
import ChoreCore

@MainActor @Observable
final class AppModel {
    /// One model for the app and for notification buttons, which can wake the app without opening it.
    static let shared = AppModel(backend: ChoreBoardApp.backend)

    enum Tab: String { case board, schedule, shared, points, settings }
    enum SharedPage: String { case shopping, costs }
    var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .board
    var sharedPage = SharedPage(rawValue: UserDefaults.standard.string(forKey: "page") ?? "") ?? .shopping

    private(set) var shopping: [ShoppingItem]?
    private(set) var expenses: [Expense]?
    /// Why shopping or costs couldn't be loaded.
    private(set) var sharedProblem: String?
    private(set) var remindedToday: Set<String> = []
    private(set) var undo: (text: String, action: () async -> Void)?
    private var undoTimer: Task<Void, Never>?

    enum Sync: Equatable { case connecting, live, failed(String) }

    private(set) var board: BoardState?
    private(set) var sync = Sync.connecting
    private(set) var today = Day(date: Date())
    private(set) var busy: Set<String> = []
    private(set) var extraWork: [ExtraWork]?
    var problem: String?

    /// The household member who uses this phone.
    var me: Int? {
        didSet {
            UserDefaults.standard.set(me, forKey: "me")
            extraWork = nil
            updateReminders()
            Task { await loadExtraWork(); await registerForPush() }
        }
    }
    let reminders = Reminders()
    let push = Push.shared

    private let backend: BoardBackend
    private var syncTask: Task<Void, Never>?
    private var lastSaved: Date?
    private static let cacheKey = "board"

    init(backend: BoardBackend) {
        self.backend = backend
        defer { push.onToken = { [weak self] in Task { await self?.registerForPush() } } }
        me = UserDefaults.standard.object(forKey: "me") == nil ? nil : UserDefaults.standard.integer(forKey: "me")
        // Show the last known board at once, so the app is useful offline.
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey) {
            board = try? JSONDecoder().decode(BoardState.self, from: data)
        }
    }

    // MARK: What's on the board

    var config: HouseConfig { board?.config ?? HouseConfig() }
    var mePerson: Person? { config.people.first { $0.id == me } }
    var needsName: Bool { !config.people.isEmpty && mePerson == nil }

    func trashPerson(on day: Day) -> Person? {
        guard let id = board?.trashPerson(on: day) else { return nil }
        return config.people.first { $0.id == id }
    }
    func names(_ group: KitchenGroup) -> String {
        group.members.map(config.name(of:)).joined(separator: " & ")
    }

    // MARK: Syncing

    /// Checks Firestore every 30 seconds while the app is open.
    func startSyncing() {
        syncTask?.cancel()
        syncTask = Task {
            while !Task.isCancelled {
                await refresh()
                if extraWork == nil { await loadExtraWork() }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func stopSyncing() { syncTask?.cancel() }

    func refresh() async {
        today = Day(date: Date())
        let started = Date()
        do {
            let fresh = try await backend.load(today: today)
            // A save finished while this was loading, so this answer may be older than what's on screen.
            if let lastSaved, lastSaved > started { return }
            if fresh != board {
                board = fresh
                WidgetCenter.shared.reloadAllTimelines()
                UserDefaults.standard.set(try? JSONEncoder().encode(fresh), forKey: Self.cacheKey)
            }
            sync = .live
            updateReminders()
            await registerForPush()
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            sync = .failed(Self.explain(error))
        }
    }

    func loadExtraWork() async {
        guard let person = me else { return }
        if let work = try? await backend.extraWork(person: person), person == me { extraWork = work }
    }

    func updateReminders() {
        guard let board, let me else { return }
        reminders.schedule(board: board, me: me, today: today)
    }

    // MARK: Push and quick actions

    /// For the button on a notification, which may have just started the app.
    func markDone(due: Day, kitchen: Bool) async -> Bool {
        await refresh()
        guard sync == .live, let board else { return false }
        if kitchen {
            guard let turn = board.kitchenTurn(on: due), turn.due == due, !turn.skipped else { return false }
            if !board.kitchenDone.contains(due) { await setKitchenDone(true, turn: turn) }
            return self.board?.kitchenDone.contains(due) == true
        }
        if !board.trashDone.contains(due) { await setTrashDone(true, due: due) }
        return self.board?.trashDone.contains(due) == true
    }

    func show(_ page: SharedPage) { tab = .shared; sharedPage = page }

    func setPush(_ on: Bool) async {
        if on {
            if await push.turnOn() { await registerForPush() }
        } else {
            let token = push.registeredToken
            push.turnOff()
            if let token {
                do { try await backend.unregisterDevice(token: token) } catch { problem = Self.explain(error) }
            }
        }
    }

    /// Ties this phone to whoever is using it. Runs after every sync, but only writes when something changed.
    func registerForPush() async {
        guard push.isOn, let person = mePerson, let token = push.token, push.needsRegistering(person) else { return }
        do {
            let old = push.registeredToken
            try await backend.registerDevice(token: token, person: person)
            push.registered(person)
            if let old, old != token { try? await backend.unregisterDevice(token: old) }
        } catch {
            push.failed("Couldn't register this phone: \(Self.explain(error))")
        }
    }

    private static func explain(_ error: Error) -> String {
        if let url = error as? URLError {
            return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(url.code)
                ? "You're offline" : "Can't reach Firebase"
        }
        if let firebase = error as? FirebaseError, firebase.code == 403 {
            return "Firebase refused access. New features need a new rule there; see docs/FIREBASE-RULES.md in the app's GitHub repository."
        }
        return error.localizedDescription
    }

    // MARK: Changes

    /// Runs one change, then reloads. `key` marks the control as busy so it can't be tapped twice.
    @discardableResult
    private func change(_ key: String, _ work: () async throws -> Void) async -> Bool {
        guard busy.insert(key).inserted else { return false }
        defer { busy.remove(key) }
        do {
            try await work()
            lastSaved = Date()
            await refresh()
            return true
        } catch {
            problem = Self.explain(error)
            return false
        }
    }

    func setTrashDone(_ done: Bool, due: Day) async {
        guard let person = trashPerson(on: due) else { return }
        await change("trash-\(due)") { try await backend.setTrashDone(done, due: due, person: person) }
    }

    func setKitchenDone(_ done: Bool, turn: KitchenTurn) async {
        await change("kitchen-\(turn.due)") { try await backend.setKitchenDone(done, turn: turn, config: config) }
    }

    func reassign(due: Day, to person: Person?) async {
        await change("reassign-\(due)") { try await backend.reassign(due: due, to: person) }
    }

    func sendAlert() async {
        let due = today.dueSunday
        guard let person = trashPerson(on: due) else { return }
        await change("alert") {
            if try await !backend.sendTrashAlert(due: due, onDuty: person, reporter: mePerson) {
                problem = "Someone already sent an alert to \(person.name)."
            }
        }
    }

    func cancelAlert() async {
        guard let id = board?.pendingAlertID else { return }
        await change("alert") { try await backend.cancelAlert(id: id) }
    }

    func saveExtraWork(_ note: String, editing id: String?) async -> Bool {
        guard let person = mePerson else { return false }
        let saved = await change("work") {
            if let id { try await backend.editExtraWork(id: id, note: note) }
            else { try await backend.addExtraWork(note: note, person: person, day: today) }
        }
        await loadExtraWork()
        return saved
    }

    func removeExtraWork(_ work: ExtraWork) async {
        await change("work") { try await backend.removeExtraWork(id: work.id, person: work.personID) }
        await loadExtraWork()
    }

    // MARK: Shopping and costs

    func loadShared() async {
        guard me != nil else { return }
        do {
            let started = Date()
            let items: [ShoppingItem]?, costs: [Expense]?
            switch sharedPage {
            case .shopping: (items, costs) = (try await backend.shopping(), nil)
            case .costs: (items, costs) = (nil, try await backend.expenses())
            }
            if let lastSaved, lastSaved > started { return }
            if let items { shopping = items }
            if let costs { expenses = costs }
            sharedProblem = nil
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            sharedProblem = Self.explain(error)
        }
    }

    /// Shows a change at once, saves it, then reloads so a failed save is put right again.
    @discardableResult
    private func changeShared(_ work: () async throws -> Void) async -> Bool {
        var saved = true
        lastSaved = Date()      // ignore anything that started loading before this
        do { try await work() } catch { problem = Self.explain(error); saved = false }
        lastSaved = Date()
        await loadShared()
        return saved
    }

    private func offerUndo(_ text: String, _ action: @escaping () async -> Void) {
        undoTimer?.cancel()
        undo = (text, action)
        undoTimer = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { undo = nil }
        }
    }

    func performUndo() async {
        guard let action = undo?.action else { return }
        undoTimer?.cancel()
        undo = nil
        await action()
    }

    private func put(_ items: [ShoppingItem]) {
        let ids = Set(items.map(\.id))
        shopping = ((shopping ?? []).filter { !ids.contains($0.id) } + items).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    func saveShopping(_ items: [ShoppingItem]) async {
        put(items)
        await changeShared { try await backend.save(items) }
    }

    func addShopping(_ name: String) async { await saveShopping([ShoppingItem(name: name, addedBy: me ?? -1)]) }

    func removeShopping(_ items: [ShoppingItem]) async {
        guard !items.isEmpty else { return }
        let ids = Set(items.map(\.id))
        shopping?.removeAll { ids.contains($0.id) }
        if await changeShared({ try await backend.remove(items) }) {
            offerUndo(items.count == 1 ? "Removed \(items[0].name)" : "Removed \(items.count) items") { [weak self] in await self?.saveShopping(items) }
        }
    }

    func saveExpense(_ expense: Expense) async -> Bool {
        guard busy.insert("cost").inserted else { return false }
        defer { busy.remove("cost") }
        return await changeShared { try await backend.save(expense) }
    }

    func removeExpense(_ expense: Expense) async {
        expenses?.removeAll { $0.id == expense.id }
        if await changeShared({ try await backend.remove(expense) }) {
            offerUndo(expense.isPayment ? "Removed the payment" : "Removed \(expense.title)") { [weak self] in _ = await self?.saveExpense(expense) }
        }
    }

    func settle(_ debt: Debt) async {
        _ = await saveExpense(Expense(title: "Payment", cents: debt.cents, paidBy: debt.from, sharedBy: [debt.to], date: today, isPayment: true))
    }

    func remind(_ debts: [Debt]) async {
        guard busy.insert("remind").inserted else { return }
        defer { busy.remove("remind") }
        var already: [String] = []
        do {
            for debt in debts {
                if try await !backend.remind(debt, config: config, today: today) { already.append(config.name(of: debt.from)) }
                remindedToday.insert(reminderKey(debt))
            }
            if !already.isEmpty { problem = "\(already.formatted(.list(type: .and))) already got a reminder today." }
        } catch { problem = Self.explain(error) }
    }

    func wasReminded(_ debt: Debt) -> Bool { remindedToday.contains(reminderKey(debt)) }
    private func reminderKey(_ debt: Debt) -> String { "\(debt.id) \(today)" }

    // MARK: Away

    /// Why this kitchen turn isn't the plain rotation, or who in the group is away. Nil when there's nothing to say.
    func awayNote(_ turn: KitchenTurn) -> String? {
        guard let board, !turn.skipped else { return nil }
        var notes: [String] = []
        if let swap = board.kitchenSwap(on: turn.due) {
            notes.append(swap.due > turn.due ? "Covering for \(names(swap.group)), who take \(swap.due.short)" : "Making up for \(names(swap.group)), who covered \(swap.due.short)")
        }
        let away = turn.group.members.filter { board.isAway($0, on: turn.due) }
        if !away.isEmpty {
            let who = away.map(config.name(of:)).joined(separator: " & ") + (away.count == 1 ? " is away" : " are away")
            notes.append(away.count == turn.group.members.count && board.kitchenFix(for: turn).isEmpty && !board.kitchenDone.contains(turn.due)
                         ? "\(who), and no other group can take it" : who)
        }
        return notes.isEmpty ? nil : notes.joined(separator: ". ")
    }

    /// The button for a kitchen turn whose whole group is away but was never swapped, e.g. dates saved by an older version.
    func kitchenFixLabel(_ turn: KitchenTurn) -> String? {
        guard let board, let first = board.kitchenFix(for: turn).last, awayEntry(turn) != nil else { return nil }
        if first.to == BoardState.skipped { return "Mark as no cleaning" }
        return board.config.activeGroups.first { $0.id == board.kitchenFix(for: turn)[0].to }.map { "Give this week to \(names($0))" }
    }

    func fixKitchen(_ turn: KitchenTurn) async {
        guard let board, let absence = awayEntry(turn) else { return }
        let changes = board.kitchenFix(for: turn)
        guard !changes.isEmpty else { return }
        await change("kitchen-\(turn.due)") { try await backend.add(changes, to: absence) }
    }

    private func awayEntry(_ turn: KitchenTurn) -> Absence? {
        board?.absences.first { turn.group.members.contains($0.personID) && $0.covers(turn.due) }
    }

    func plan(_ absence: Absence) -> (absence: Absence, uncovered: [Day])? { board?.planning(absence, today: today) }
    func saveAbsence(_ absence: Absence) async -> Bool { await change("away") { try await backend.save(absence, config: config) } }
    func cancelAbsence(_ absence: Absence) async { await change("away") { try await backend.cancel(absence, config: config) } }

    // MARK: Settings

    func save(_ draft: HouseConfig) async -> Bool {
        guard let board else { return false }
        return await change("settings") { try await backend.save(SettingsPlan(editing: draft, from: board, today: today)) }
    }
}
