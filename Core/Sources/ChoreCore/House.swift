import Foundation

// Shopping, shared costs and away dates.

public struct ShoppingItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var bought: Bool
    public var addedBy: Int
    public var createdAt: Date

    public init(id: String = Firestore.newID(), name: String, bought: Bool = false, addedBy: Int, createdAt: Date = Date()) {
        self.id = id; self.name = name; self.bought = bought; self.addedBy = addedBy; self.createdAt = createdAt
    }
}

public enum Money {
    /// Reads "12", "12,5" or "12.50" as cents. Nil for anything else, zero, or more than a million.
    public static func cents(from text: String) -> Int? {
        let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = clean.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let digits = { (s: String) in s.allSatisfy { ("0"..."9").contains($0) } }
        guard (1...2).contains(parts.count), parts.allSatisfy(digits), !parts[0].isEmpty, parts[0].count <= 7, let whole = Int(parts[0]) else { return nil }
        var rest = 0
        if parts.count == 2 {
            guard (1...2).contains(parts[1].count), let n = Int(parts[1]) else { return nil }
            rest = parts[1].count == 1 ? n * 10 : n
        }
        let total = whole * 100 + rest
        return (1...100_000_000).contains(total) ? total : nil
    }
}

/// Something one person paid for several. Paying someone back is the same thing with one person in `sharedBy`.
public struct Expense: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var cents: Int
    public var paidBy: Int
    public var sharedBy: [Int]
    public var date: Day
    public var isPayment: Bool
    public var createdAt: Date

    public init(id: String = Firestore.newID(), title: String, cents: Int, paidBy: Int, sharedBy: [Int], date: Day, isPayment: Bool = false, createdAt: Date = Date()) {
        self.id = id; self.title = title; self.cents = cents; self.paidBy = paidBy; self.sharedBy = sharedBy
        self.date = date; self.isPayment = isPayment; self.createdAt = createdAt
    }

    /// What each person's part comes to. Odd cents go to the first people by id, so the parts always add up.
    public var shares: [Int: Int] {
        let ids = Set(sharedBy).sorted()
        guard !ids.isEmpty else { return [:] }
        return Dictionary(uniqueKeysWithValues: ids.enumerated().map { i, id in
            (id, cents / ids.count + (i < cents % ids.count ? 1 : 0))
        })
    }
}

/// One payment that would help settle up.
public struct Debt: Identifiable, Hashable, Sendable {
    public let from: Int, to: Int, cents: Int
    public var id: String { "\(from)-\(to)" }
    public init(from: Int, to: Int, cents: Int) { self.from = from; self.to = to; self.cents = cents }

    /// The fewest simple payments that bring everyone to zero. Every phone works out the same list.
    public static func settling(_ expenses: [Expense]) -> [Debt] {
        var balance: [Int: Int] = [:]      // positive: is owed money
        for e in expenses where !e.sharedBy.isEmpty {
            balance[e.paidBy, default: 0] += e.cents
            for (id, share) in e.shares { balance[id, default: 0] -= share }
        }
        var debts: [Debt] = []
        while let owed = balance.filter({ $0.value > 0 }).max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }),
              let owing = balance.filter({ $0.value < 0 }).min(by: { ($0.value, $0.key) < ($1.value, $1.key) }) {
            let cents = min(owed.value, -owing.value)
            debts.append(Debt(from: owing.key, to: owed.key, cents: cents))
            balance[owed.key]! -= cents
            balance[owing.key]! += cents
        }
        return debts
    }
}

/// Dates someone is away, and the weeks that were swapped because of it.
public struct Absence: Identifiable, Hashable, Codable, Sendable {
    /// One changed week. `before` is the reassignment that was there already, if any.
    public struct Change: Hashable, Codable, Sendable {
        public let due: Day, to: Int, before: Int?
        public init(due: Day, to: Int, before: Int?) { self.due = due; self.to = to; self.before = before }
    }
    /// One changed kitchen turn. `to` is a group id or `BoardState.skipped`; `partner` is the turn it was swapped with.
    public struct KitchenChange: Hashable, Codable, Sendable {
        public let due: Day, to: Int, before: Int?, partner: Day?
        public init(due: Day, to: Int, before: Int?, partner: Day?) { self.due = due; self.to = to; self.before = before; self.partner = partner }
    }
    public let id: String
    public let personID: Int
    public let from: Day, to: Day
    public var changes: [Change]
    public var kitchenChanges: [KitchenChange]

    public init(id: String = Firestore.newID(), personID: Int, from: Day, to: Day, changes: [Change] = [], kitchenChanges: [KitchenChange] = []) {
        self.id = id; self.personID = personID; self.from = from; self.to = to; self.changes = changes; self.kitchenChanges = kitchenChanges
    }

    public func covers(_ day: Day) -> Bool { from <= day && day <= to }
}

extension BoardState {
    public func isAway(_ person: Int, on day: Day) -> Bool {
        absences.contains { $0.personID == person && $0.covers(day) }
    }

    /// Nobody in the group is around on that day.
    public func isAway(_ group: KitchenGroup, on day: Day) -> Bool {
        !group.members.isEmpty && group.members.allSatisfy { isAway($0, on: day) }
    }

    /// The swap that gave this kitchen turn to its group, as (other group, other turn's due date).
    public func kitchenSwap(on due: Day) -> (group: KitchenGroup, due: Day)? {
        for a in absences {
            if let c = a.kitchenChanges.first(where: { $0.due == due }), let partner = c.partner, kitchenAssigned[due] == c.to,
               let other = kitchenTurn(on: partner) { return (other.group, partner) }
        }
        return nil
    }

    /// Swaps each trash week whose Sunday falls in the absence with the next week that works for both people,
    /// so the turn is made up later. Swaps are ordinary reassignments, which the web board and Android follow too.
    public func planning(_ absence: Absence, today: Day) -> (absence: Absence, uncovered: [Day]) {
        var board = self
        board.absences.append(absence)
        let me = absence.personID
        var changed: Set<Day> = []
        var uncovered: [Day] = []
        var planned = absence
        planned.changes = []
        planned.kitchenChanges = []

        var due = max(absence.from, today).dueSunday
        while due <= absence.to {
            defer { due = due + 7 }
            guard board.trashPerson(on: due) == me, !trashDone.contains(due) else { continue }
            let swap = (1...52).lazy.map { due + $0 * 7 }.first { later in
                guard let other = board.trashPerson(on: later) else { return false }
                return other != me && !changed.contains(later) && !board.trashDone.contains(later)
                    && !board.isAway(other, on: due) && !board.isAway(me, on: later)
            }
            guard let later = swap, let other = board.trashPerson(on: later) else { uncovered.append(due); continue }
            for (week, person) in [(due, other), (later, me)] {
                planned.changes.append(.init(due: week, to: person, before: board.overrides[week]))
                board.overrides[week] = person
                changed.insert(week)
            }
        }

        // Kitchen: a group that's entirely away swaps with the next group that's free. The away group then takes
        // that group's later turn, so whoever covered gets it back. With everyone away, there's simply no cleaning.
        guard let first = board.config.kitchenTurn(on: max(absence.from, today)) else { return (planned, uncovered) }
        var swapped: Set<Day> = []
        var index = first.index
        while let turn = board.kitchenTurn(index: index), turn.due <= absence.to {
            defer { index += 1 }
            guard turn.due >= today, turn.group.members.contains(me) else { continue }
            for change in board.kitchenFix(for: turn, avoiding: swapped) {
                planned.kitchenChanges.append(change)
                board.kitchenAssigned[change.due] = change.to
                swapped.insert(change.due)
            }
        }
        return (planned, uncovered)
    }

    /// What should happen to a kitchen turn whose whole group is away: a swap with the next free group, or no cleaning
    /// when everyone is away. Empty when nothing needs to change, or nothing can.
    public func kitchenFix(for turn: KitchenTurn, avoiding: Set<Day> = []) -> [Absence.KitchenChange] {
        guard !turn.skipped, !kitchenDone.contains(turn.due), isAway(turn.group, on: turn.due) else { return [] }
        // The groups next in line cover first; the away group then takes that group's first turn after they're back.
        let later = (1...52).compactMap { kitchenTurn(index: turn.index + $0) }
        var tried: Set<Int> = []
        for cover in later where !cover.skipped && cover.group.id != turn.group.id && !tried.contains(cover.group.id) {
            tried.insert(cover.group.id)
            guard !isAway(cover.group, on: turn.due) else { continue }
            if let back = later.first(where: { $0.group.id == cover.group.id && !$0.skipped && !avoiding.contains($0.due)
                                                && !kitchenDone.contains($0.due) && !isAway(turn.group, on: $0.due) }) {
                return [.init(due: turn.due, to: cover.group.id, before: kitchenAssigned[turn.due], partner: back.due),
                        .init(due: back.due, to: turn.group.id, before: kitchenAssigned[back.due], partner: turn.due)]
            }
        }
        guard config.activeGroups.allSatisfy({ isAway($0, on: turn.due) }) else { return [] }
        var changes: [Absence.KitchenChange] = []
        // If this group was only here to cover for another, it no longer has to be paid back.
        if let swap = kitchenSwap(on: turn.due), swap.due > turn.due, !kitchenDone.contains(swap.due) {
            changes.append(.init(due: swap.due, to: turn.group.id, before: kitchenAssigned[swap.due], partner: nil))
        }
        changes.append(.init(due: turn.due, to: BoardState.skipped, before: kitchenAssigned[turn.due], partner: nil))
        return changes
    }
}
