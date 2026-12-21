#if DEBUG
import SwiftUI
import ChoreCore

/// Made-up household for screenshots. Started with the `-demo` launch argument; never talks to Firebase.
actor DemoBackend: BoardBackend {
    private var state = BoardState()
    private var work: [ExtraWork] = []
    private var items: [ShoppingItem] = []
    private var costs: [Expense] = []
    private var nudged: Set<String> = []

    init() {
        let today = Day(date: Date()), due = today.dueSunday
        state.config.people = ["Maya", "Jonas", "Priya", "Tom", "Elif"].enumerated().map { Person(id: $0, name: $1) }
        state.config.nextPersonID = 5
        state.config.trashStart = due - 70
        state.config.kitchenStartDate = due - 70
        state.config.makePairs()
        let first = UserDefaults.standard.bool(forKey: "done") ? 0 : 1      // whether this week is finished already
        state.trashDone = Set((first...9).filter { $0 != 1 }.map { due - $0 * 7 })
        state.kitchenDone = Set((first...9).map { due - $0 * 7 })
        state.overrides = [due + 14: 4]
        state.scores = [
            0: Score(points: 115, dutiesCompleted: 8, extraDuties: 7), 1: Score(points: 60, dutiesCompleted: 5, extraDuties: 2),
            2: Score(points: 85, dutiesCompleted: 6, extraDuties: 5, alertsHandled: 1), 3: Score(points: 30, dutiesCompleted: 3),
        ]
        items = ["Toilet paper", "Bin bags", "Dish soap", "Sponges"].enumerated().map {
            ShoppingItem(id: "\($0)", name: $1, bought: $0 == 3, addedBy: $0, createdAt: Date(timeIntervalSince1970: Double($0)))
        }
        costs = [Expense(id: "a", title: "Cleaning supplies", cents: 2350, paidBy: 0, sharedBy: [0, 1, 2, 3, 4], date: today - 1),
                 Expense(id: "b", title: "Pizza night", cents: 4200, paidBy: 2, sharedBy: [0, 1, 2], date: today - 3),
                 Expense(id: "c", title: "Payment", cents: 1000, paidBy: 1, sharedBy: [2], date: today - 2, isPayment: true),
                 Expense(id: "d", title: "Light bulbs", cents: 1250, paidBy: 3, sharedBy: [0, 1, 2, 3, 4], date: today - 24),
                 Expense(id: "e", title: "Vacuum cleaner", cents: 8900, paidBy: 0, sharedBy: [0, 1, 2, 3, 4], date: today - 31),
                 Expense(id: "f", title: "Payment", cents: 1780, paidBy: 4, sharedBy: [0], date: today - 33, isPayment: true)]
        state.absences = [Absence(id: "away", personID: 3, from: due - 2, to: due + 4)]
        work = [ExtraWork(id: "a", personID: 0, note: "Cleaned counter top", date: (today - 2).description, points: 5, createdAt: Date()),
                ExtraWork(id: "b", personID: 0, note: "Extra trash removed", date: (today - 9).description, points: 5, createdAt: Date())]
    }

    func shopping() -> [ShoppingItem] { items.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) } }
    func save(_ new: [ShoppingItem]) { remove(new); items += new }
    func remove(_ old: [ShoppingItem]) { items.removeAll { item in old.contains { $0.id == item.id } } }
    func expenses() -> [Expense] { costs.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) } }
    func save(_ expense: Expense) { remove(expense); costs.append(expense) }
    func remove(_ expense: Expense) { costs.removeAll { $0.id == expense.id } }
    func remind(_ debt: Debt, config: HouseConfig, today: Day) -> Bool { nudged.insert(debt.id).inserted }
    func save(_ absence: Absence, config: HouseConfig) {
        state.absences.append(absence)
        for c in absence.changes { state.overrides[c.due] = c.to }
    }
    func add(_ kitchen: [Absence.KitchenChange], to absence: Absence) {
        if let i = state.absences.firstIndex(where: { $0.id == absence.id }) { state.absences[i].kitchenChanges += kitchen }
        for c in kitchen { state.kitchenAssigned[c.due] = c.to }
    }
    func cancel(_ absence: Absence, config: HouseConfig) {
        state.absences.removeAll { $0.id == absence.id }
        for c in absence.changes { state.overrides[c.due] = c.before }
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

/// Screens the build photographs that can't be reached with a launch argument alone.
struct DebugScreen: View {
    @Environment(AppModel.self) private var model
    let name: String
    var body: some View {
        Group {
            switch name {
            case "household": NavigationStack { HouseholdEditor(config: model.config) }
            case "away": AwayView()
            case "history": NavigationStack { CostHistory() }.task { model.sharedPage = .costs; await model.loadShared() }
            default:
                VStack(spacing: 24) {
                    tile(.small, 164); tile(.medium, 345)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.wall)
    }
    private func tile(_ size: WidgetBoard.Size, _ width: CGFloat) -> some View {
        WidgetBoard(board: model.board, today: model.today, size: size)
            .padding(16).frame(width: width, height: 164).background(Color.board, in: .rect(cornerRadius: 22))
    }
}
#endif
