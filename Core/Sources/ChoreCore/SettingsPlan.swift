import Foundation

/// Edited household settings, checked and ready to save.
public struct SettingsPlan: Sendable {
    public var config: HouseConfig
    /// Set when the new list would hand this week's trash to someone else mid-week.
    public var keepOnDuty: (due: Day, person: Person)?

    public init(editing draft: HouseConfig, from current: BoardState, today: Day) throws {
        var new = draft
        let old = current.config

        new.people = draft.people.map { Person(id: $0.id, name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard !new.people.isEmpty else { throw BoardProblem("Add at least one person.") }
        guard new.people.allSatisfy({ !$0.name.isEmpty }), Set(new.people.map { $0.name.lowercased() }).count == new.people.count else {
            throw BoardProblem("Every person needs a name of their own.")
        }
        guard new.trashStart.isSunday else { throw BoardProblem("The first trash due date must be a Sunday.") }
        guard new.kitchenStart.isSunday else { throw BoardProblem("The first kitchen due date must be a Sunday.") }

        let ids = Set(new.people.map(\.id))
        new.groups = draft.groups.enumerated().map { i, g in
            let name = g.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return KitchenGroup(id: g.id, name: name.isEmpty ? "Group \(i + 1)" : name, members: g.members.filter(ids.contains))
        }
        guard new.groups.allSatisfy({ !$0.members.isEmpty }) else {
            throw BoardProblem("Every kitchen group needs at least one person. Add someone or delete the empty group.")
        }
        guard Set(new.groups.map { $0.name.lowercased() }).count == new.groups.count else {
            throw BoardProblem("Every kitchen group needs a name of its own.")
        }
        new.nextPersonID = max(draft.nextPersonID, (ids.max() ?? -1) + 1)
        new.nextGroupID = max(draft.nextGroupID, (new.groups.map(\.id).max() ?? 0) + 1)

        // If the groups changed, keep whoever is cleaning right now in place.
        let due = today.dueSunday
        let rotaChanged = old.kitchenIntervalWeeks != new.kitchenIntervalWeeks
            || old.groups.map(\.id) != new.groups.map(\.id) || old.groups.map(\.members) != new.groups.map(\.members)
        new.kitchenStartDate = new.kitchenStart
        if new.kitchenStart == old.kitchenStart, rotaChanged, let now = old.kitchenTurn(on: today),
           let at = new.activeGroups.firstIndex(where: { $0.id == now.group.id }) {
            new.kitchenStartDate = due - at * new.kitchenIntervalWeeks * 7
        }

        config = new
        var after = current
        after.config = new
        if new.trashStart == old.trashStart, let was = current.trashPerson(on: due), after.trashPerson(on: due) != was,
           let person = new.people.first(where: { $0.id == was }) {
            keepOnDuty = (due, person)
        }
    }
}

extension HouseConfig {
    public mutating func addPerson(named name: String) {
        people.append(Person(id: nextPersonID, name: name))
        nextPersonID += 1
    }

    public mutating func addGroup() {
        groups.append(KitchenGroup(id: nextGroupID, name: "Group \(groups.count + 1)", members: []))
        nextGroupID += 1
    }

    /// Pairs everyone up in list order; an odd person out joins the last pair.
    public mutating func makePairs() {
        var pairs = stride(from: 0, to: people.count, by: 2).map { people[$0..<min($0 + 2, people.count)].map(\.id) }
        if pairs.count > 1, pairs[pairs.count - 1].count == 1 {
            let lone = pairs.removeLast()
            pairs[pairs.count - 1] += lone
        }
        groups = []
        for members in pairs {
            addGroup()
            groups[groups.count - 1].members = members
        }
    }
}
