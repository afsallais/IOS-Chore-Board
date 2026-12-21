import Foundation

public struct Person: Identifiable, Hashable, Codable, Sendable {
    /// Permanent id. Points, history and overrides are stored under it, never under list position.
    public var id: Int
    public var name: String
    public init(id: Int, name: String) { self.id = id; self.name = name }
}

public struct KitchenGroup: Identifiable, Hashable, Codable, Sendable {
    public var id: Int
    public var name: String
    public var members: [Int]
    public init(id: Int, name: String, members: [Int]) { self.id = id; self.name = name; self.members = members }
}

public struct KitchenTurn: Hashable, Sendable {
    public let index: Int
    public let due: Day
    public var group: KitchenGroup
    /// Everyone was away, so there's no cleaning this time.
    public var skipped = false
}

/// The shared `settings/config` document.
public struct HouseConfig: Hashable, Codable, Sendable {
    public var people: [Person] = []
    public var nextPersonID = 0
    public var trashStart = Day(year: 2026, month: 9, day: 13)
    public var kitchenIntervalWeeks = 1
    /// Nil until the kitchen gets its own first due date; the trash start is used until then.
    public var kitchenStartDate: Day?
    public var groups: [KitchenGroup] = []
    public var nextGroupID = 1

    public init() {}

    public init(fields: [String: FSValue]) {
        self.init()
        if let names = fields["names"]?.array?.map({ $0.string ?? "" }), !names.isEmpty {
            let stored = fields["ids"]?.array?.compactMap(\.int) ?? []
            let valid = stored.count == names.count && stored.allSatisfy { $0 >= 0 } && Set(stored).count == names.count
            let ids = valid ? stored : Array(names.indices)   // older data: id = position
            people = zip(ids, names).map { Person(id: $0, name: $1) }
            nextPersonID = max((ids.max() ?? -1) + 1, fields["nextId"]?.int ?? 0)
        }
        if let day = fields["startDate"]?.string.flatMap(Day.init(_:)) { trashStart = day }
        if let kitchen = fields["kitchen"]?.map {
            if let weeks = kitchen["intervalWeeks"]?.int, (1...8).contains(weeks) { kitchenIntervalWeeks = weeks }
            kitchenStartDate = kitchen["startDate"]?.string.flatMap(Day.init(_:))
            groups = (kitchen["groups"]?.array ?? []).compactMap { item in
                guard let g = item.map, let id = g["id"]?.int else { return nil }
                let name = g["name"]?.string ?? ""
                return KitchenGroup(id: id, name: name.isEmpty ? "Group" : name,
                                    members: (g["members"]?.array ?? []).compactMap(\.int))
            }
            nextGroupID = max((groups.map(\.id).max() ?? 0) + 1, kitchen["nextGroupId"]?.int ?? 1)
        }
    }

    public var kitchenStart: Day { kitchenStartDate ?? trashStart }

    public func name(of id: Int) -> String {
        people.first { $0.id == id }?.name ?? "Former member"
    }

    /// Groups with at least one current household member.
    public var activeGroups: [KitchenGroup] {
        let ids = Set(people.map(\.id))
        return groups.compactMap { g in
            let members = g.members.filter(ids.contains)
            return members.isEmpty ? nil : KitchenGroup(id: g.id, name: g.name, members: members)
        }
    }

    /// Whose turn the plain rotation gives for the week containing `day`.
    public func rotationPerson(on day: Day) -> Int? {
        guard !people.isEmpty else { return nil }
        let week = floorDiv((day - trashStart) + 6, 7)
        return people[floorMod(week, people.count)].id
    }

    public func kitchenTurn(index: Int) -> KitchenTurn? {
        let groups = activeGroups
        guard !groups.isEmpty else { return nil }
        return KitchenTurn(index: index, due: kitchenStart + index * kitchenIntervalWeeks * 7,
                           group: groups[floorMod(index, groups.count)])
    }

    /// The cleaning turn that contains `day`. Turns end on their due date.
    public func kitchenTurn(on day: Day) -> KitchenTurn? {
        let length = kitchenIntervalWeeks * 7
        return kitchenTurn(index: -floorDiv(-(day - kitchenStart), length))
    }
}

public struct Score: Hashable, Codable, Sendable {
    public var points = 0
    public var dutiesCompleted = 0
    public var extraDuties = 0
    public var alertsHandled = 0
    public var achievements: [String] = []

    public init(points: Int = 0, dutiesCompleted: Int = 0, extraDuties: Int = 0, alertsHandled: Int = 0, achievements: [String] = []) {
        self.points = points; self.dutiesCompleted = dutiesCompleted; self.extraDuties = extraDuties
        self.alertsHandled = alertsHandled; self.achievements = achievements
    }

    public init(fields: [String: FSValue]) {
        points = fields.count("points")
        dutiesCompleted = fields.count("dutiesCompleted")
        extraDuties = fields.count("extraDuties")
        alertsHandled = fields.count("alertsHandled")
        achievements = fields["achievements"]?.array?.compactMap(\.string) ?? []
    }

    /// Badge ids in display order: the stored ones plus any the counters have already earned.
    public var badges: [String] {
        var earned = Set(achievements)
        if points >= 100 { earned.insert("householdHero") }
        if dutiesCompleted >= 3 { earned.insert("onARoll") }
        if dutiesCompleted >= 5 { earned.insert("reliable") }
        if extraDuties >= 1 { earned.insert("extraHands") }
        if alertsHandled >= 1 { earned.insert("quickResponder") }
        if points >= 250 { earned.insert("legend") }
        return ["householdHero", "onARoll", "reliable", "extraHands", "quickResponder", "legend"].filter(earned.contains)
    }
}

public struct ExtraWork: Identifiable, Hashable, Sendable {
    public let id: String
    public var personID: Int
    public var note: String
    public var date: String
    public var points: Int
    public var createdAt: Date?

    public init(id: String, personID: Int, note: String, date: String, points: Int, createdAt: Date?) {
        self.id = id; self.personID = personID; self.note = note; self.date = date
        self.points = points; self.createdAt = createdAt
    }
}

/// Everything the board shows, as last read from Firestore.
public struct BoardState: Hashable, Codable, Sendable {
    public var config = HouseConfig()
    public var trashDone: Set<Day> = []
    public var kitchenDone: Set<Day> = []
    public var overrides: [Day: Int] = [:]
    public var scores: [Int: Score] = [:]
    /// The pending "trash is full" alert for the current week, if any.
    public var pendingAlertID: String?
    public var absences: [Absence] = []
    /// Kitchen turns given to another group, by due date. `BoardState.skipped` means everyone is away.
    public var kitchenAssigned: [Day: Int] = [:]
    public static let skipped = -1

    public init() {}

    /// The cleaning turn as it really is, after swaps for people who are away.
    public func kitchenTurn(index: Int) -> KitchenTurn? {
        guard var turn = config.kitchenTurn(index: index), let id = kitchenAssigned[turn.due] else { return config.kitchenTurn(index: index) }
        if id == Self.skipped { turn.skipped = true }
        else if let group = config.activeGroups.first(where: { $0.id == id }) { turn.group = group }
        return turn
    }

    public func kitchenTurn(on day: Day) -> KitchenTurn? {
        config.kitchenTurn(on: day).flatMap { kitchenTurn(index: $0.index) }
    }

    /// The override for this day's week, if it names someone who still lives here.
    public func override(on day: Day) -> Int? {
        guard let id = overrides[day.dueSunday], config.people.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    public func trashPerson(on day: Day) -> Int? {
        override(on: day) ?? config.rotationPerson(on: day)
    }

    public var leaderboard: [(person: Person, score: Score)] {
        config.people.map { ($0, scores[$0.id] ?? Score()) }.sorted {
            $0.1.points != $1.1.points ? $0.1.points > $1.1.points
                : $0.0.name.localizedCaseInsensitiveCompare($1.0.name) == .orderedAscending
        }
    }
}

extension Dictionary where Key == String, Value == FSValue {
    /// A counter that is never negative, however it was stored.
    func count(_ key: String) -> Int { Swift.max(0, self[key]?.int ?? 0) }
}
