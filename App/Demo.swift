#if DEBUG
import Foundation
import ChoreCore

/// Made-up household for screenshots. Started with the `-demo` launch argument; never talks to Firebase.
actor DemoBackend: BoardBackend {
    private var state = BoardState()
    private var work: [ExtraWork] = []

    init() {
        let today = Day(date: Date()), due = today.dueSunday
        state.config.people = ["Maya", "Jonas", "Priya", "Tom", "Elif"].enumerated().map { Person(id: $0, name: $1) }
        state.config.nextPersonID = 5
        state.config.trashStart = due - 70
        state.config.kitchenStartDate = due - 70
        state.config.makePairs()
        state.trashDone = Set((1...9).filter { $0 != 1 }.map { due - $0 * 7 })
        state.kitchenDone = Set((0...9).map { due - $0 * 7 })
        state.overrides = [due + 14: 4]
        state.scores = [
            0: Score(points: 115, dutiesCompleted: 8, extraDuties: 7), 1: Score(points: 60, dutiesCompleted: 5, extraDuties: 2),
            2: Score(points: 85, dutiesCompleted: 6, extraDuties: 5, alertsHandled: 1), 3: Score(points: 30, dutiesCompleted: 3),
        ]
        work = [ExtraWork(id: "a", personID: 0, note: "Cleaned counter top", date: (today - 2).description, points: 5, createdAt: Date()),
                ExtraWork(id: "b", personID: 0, note: "Extra trash removed", date: (today - 9).description, points: 5, createdAt: Date())]
    }

    func load(today: Day) -> BoardState { state }
    func setTrashDone(_ done: Bool, due: Day, person: Person) { if done { state.trashDone.insert(due) } else { state.trashDone.remove(due) } }
    func setKitchenDone(_ done: Bool, turn: KitchenTurn, config: HouseConfig) {
        if done { state.kitchenDone.insert(turn.due) } else { state.kitchenDone.remove(turn.due) }
    }
    func reassign(due: Day, to person: Person?) { state.overrides[due] = person?.id }
    func sendTrashAlert(due: Day, onDuty: Person, reporter: Person?) -> Bool { state.pendingAlertID = "demo"; return true }
    func cancelAlert(id: String) { state.pendingAlertID = nil }
    func extraWork(person: Int) -> [ExtraWork] { work.filter { $0.personID == person } }
    func addExtraWork(note: String, person: Person, day: Day) {
        work.insert(ExtraWork(id: UUID().uuidString, personID: person.id, note: note, date: day.description, points: 5, createdAt: Date()), at: 0)
        state.scores[person.id, default: Score()].points += 5
    }
    func editExtraWork(id: String, note: String) { if let i = work.firstIndex(where: { $0.id == id }) { work[i].note = note } }
    func removeExtraWork(id: String, person: Int) { work.removeAll { $0.id == id } }
    func save(_ plan: SettingsPlan) { state.config = plan.config }
    func registerDevice(token: String, person: Person) {}
    func unregisterDevice(token: String) {}
}
#endif
