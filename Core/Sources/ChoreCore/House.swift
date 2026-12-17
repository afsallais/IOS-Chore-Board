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
    public let id: String
    public let personID: Int
    public let from: Day, to: Day
    public var changes: [Change]

    public init(id: String = Firestore.newID(), personID: Int, from: Day, to: Day, changes: [Change] = []) {
        self.id = id; self.personID = personID; self.from = from; self.to = to; self.changes = changes
    }

    public func covers(_ day: Day) -> Bool { from <= day && day <= to }
}

extension BoardState {
    public func isAway(_ person: Int, on day: Day) -> Bool {
        absences.contains { $0.personID == person && $0.covers(day) }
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
        return (planned, uncovered)
    }
}
