import SwiftUI
import ChoreCore

struct WhoAreYouView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NavigationStack {
            List(model.config.people) { person in
                Button(person.name) { model.me = person.id }.font(.sign(26)).foregroundStyle(Color.paper).listRowBackground(Color.board)
            }
            .scrollContentBackground(.hidden)
            .background(Color.wall)
            .navigationTitle("Who are you?")
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var remindersBlocked = false
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                if !model.config.people.isEmpty {
                    Section("This phone") {
                        Picker("You are", selection: $model.me) {
                            if model.mePerson == nil { Text("Choose").tag(Int?.none) }
                            ForEach(model.config.people) { Text($0.name).tag(Int?.some($0.id)) }
                        }
                    }
                    .listRowBackground(Color.board)
                }
                Section {
                    Toggle("Alerts from the household", isOn: Binding(get: { model.push.isOn }, set: { on in Task { await model.setPush(on) } }))
                        .disabled(!model.push.isAvailable)
                } header: { Text("Notifications") } footer: {
                    if !model.push.isAvailable { Text(Push.needsTestFlight) }
                    else if let problem = model.push.problem { Text(problem).foregroundStyle(Color.coral) }
                    else if model.push.isOn { Text(model.push.isRegistered ? "On. You'll be told when the trash is full in your week, or when someone reminds you about shared costs." : "Connecting…") }
                    else { Text("Get told when the trash is full in your week, or when someone reminds you about shared costs.") }
                }
                .listRowBackground(Color.board)
                Section {
                    Toggle("Remind me on my duty days", isOn: Binding(get: { model.reminders.isOn }, set: { on in
                        Task {
                            if await model.reminders.turn(on: on) { model.updateReminders() } else { remindersBlocked = true }
                        }
                    }))
                    if model.reminders.isOn { DatePicker("At", selection: reminderTime, displayedComponents: .hourAndMinute) }
                } footer: {
                    Text("Reminders follow the rotation as of the last time you opened the app. Hold one down to mark the duty done from there.")
                }
                .listRowBackground(Color.board)
                Section {
                    Picker("Theme", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue) } }
                }
                .listRowBackground(Color.board)
                if model.board != nil {
                    Section {
                        NavigationLink("People, dates and kitchen groups") { HouseholdEditor(config: model.config) }
                    } header: { Text("Household") } footer: { Text("Changes here are shared with everyone.") }
                    .listRowBackground(Color.board)
                }
                Section { SyncBadge() }.listRowBackground(Color.board)
            }
            .scrollContentBackground(.hidden)
            .background(Color.wall)
            .navigationTitle("Settings")
            .alert("Notifications are off", isPresented: $remindersBlocked) {
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                Button("Not now", role: .cancel) {}
            } message: { Text("Allow notifications for Chore Board in iOS Settings, then switch reminders on again.") }
        }
    }

    private var reminderTime: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: model.reminders.minutes / 60, minute: model.reminders.minutes % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.reminders.minutes = (c.hour ?? 18) * 60 + (c.minute ?? 0)
            model.updateReminders()
        }
    }
}

/// Edits a copy of the shared settings. Nothing changes for the household until Save.
struct HouseholdEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HouseConfig
    @State private var newName = ""
    @State private var confirmPairs = false
    private let original: HouseConfig

    init(config: HouseConfig) {
        original = config
        _draft = State(initialValue: config)
    }

    var body: some View {
        Form {
            Group {
            Section {
                ForEach($draft.people) { $person in TextField("Name", text: $person.name) }
                    .onMove { draft.people.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { draft.people.remove(atOffsets: $0) }
                HStack {
                    TextField("Add a person", text: $newName).onSubmit(add)
                    Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("People, in trash order") } footer: {
                Text("Drag to reorder. This week's person stays on duty. Points of people you remove are kept but hidden.")
            }
            Section {
                sundayPicker("First trash due date", day: $draft.trashStart)
            } footer: { Text("The Sunday when the first person on the list is due.") }
            Section("Kitchen") {
                Stepper(draft.kitchenIntervalWeeks == 1 ? "New group every week" : "New group every \(draft.kitchenIntervalWeeks) weeks",
                        value: $draft.kitchenIntervalWeeks, in: 1...8)
                sundayPicker("First kitchen due date", day: Binding(get: { draft.kitchenStart }, set: { draft.kitchenStartDate = $0 }))
            }
            ForEach($draft.groups) { $group in
                Section {
                    TextField("Group name", text: $group.name)
                    ForEach(group.members.filter(isHere), id: \.self) { id in Text(draft.name(of: id)) }
                        .onDelete { offsets in
                            let shown = group.members.filter(isHere)
                            let gone = offsets.map { shown[$0] }
                            group.members.removeAll(where: gone.contains)
                        }
                    if !unassigned.isEmpty {
                        Menu("Add someone") {
                            ForEach(unassigned) { person in Button(person.name) { group.members.append(person.id) } }
                        }
                    }
                    Button("Delete group", role: .destructive) { draft.groups.removeAll { $0.id == group.id } }
                }
            }
            Section {
                Button("Add a kitchen group") { draft.addGroup() }
                Button("Make pairs automatically") { if draft.groups.isEmpty { draft.makePairs() } else { confirmPairs = true } }
            } footer: {
                if !draft.groups.isEmpty, !unassigned.isEmpty {
                    Text("Not in a group: \(unassigned.map(\.name).formatted(.list(type: .and))).")
                }
            }
            }
            .listRowBackground(Color.board)
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(Color.wall)
        .navigationTitle("Household")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(draft != original)
        .toolbar {
            if draft != original {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.save(draft) { dismiss() } } }.disabled(model.busy.contains("settings"))
                }
            }
        }
        .confirmationDialog("Replace the current groups with pairs?", isPresented: $confirmPairs, titleVisibility: .visible) {
            Button("Replace groups", role: .destructive) { draft.makePairs() }
        }
    }

    private func isHere(_ id: Int) -> Bool { draft.people.contains { $0.id == id } }

    private var unassigned: [Person] {
        let taken = Set(draft.groups.flatMap(\.members))
        return draft.people.filter { !taken.contains($0.id) }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        draft.addPerson(named: name)
        newName = ""
    }

    /// Any day can be tapped; the Sunday of that week is used.
    private func sundayPicker(_ title: String, day: Binding<Day>) -> some View {
        DatePicker(title, selection: Binding(get: { day.wrappedValue.date }, set: { day.wrappedValue = Day(date: $0).dueSunday }),
                   displayedComponents: .date)
    }
}
