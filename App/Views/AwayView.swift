import SwiftUI
import ChoreCore

struct AwayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var person: Int?
    @State private var from = Date()
    @State private var to = Date().addingTimeInterval(7 * 86_400)
    @State private var cancelling: Absence?

    var body: some View {
        let upcoming = (model.board?.absences ?? []).filter { $0.to >= model.today }
        NavigationStack {
            Form {
                Group {
                    if !upcoming.isEmpty {
                        Section("Who's away") {
                            ForEach(upcoming) { a in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.config.name(of: a.personID)).fontWeight(.semibold).foregroundStyle(Color.paper)
                                        Text("\(a.from.short) – \(a.to.short)").font(.subheadline).foregroundStyle(Color.muted)
                                    }
                                    Spacer()
                                    Button("Cancel") { cancelling = a }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    Section("Add dates") {
                        Picker("Who", selection: $person) { ForEach(model.config.people) { Text($0.name).tag(Int?.some($0.id)) } }
                        DatePicker("First day away", selection: $from, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                        DatePicker("Last day away", selection: $to, in: from..., displayedComponents: .date)
                    }
                    preview
                }
                .listRowBackground(Color.board)
            }
            .scrollContentBackground(.hidden)
            .background(Color.wall)
            .navigationTitle("Away")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear { if person == nil { person = model.me } }
            .onChange(of: from) { if to < from { to = from } }
            .disabled(model.busy.contains("away"))
            .alert("Cancel these dates?", isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }), presenting: cancelling) { a in
                Button("Cancel dates", role: .destructive) { Task { await model.cancelAbsence(a) } }
                Button("Keep", role: .cancel) {}
            } message: { _ in Text("Swapped weeks go back to how they were, unless one of them is already done or was changed since.") }
            .problemAlert()
        }
    }

    /// Shows exactly what will change before anything is saved.
    @ViewBuilder private var preview: some View {
        if let person, let plan = model.plan(Absence(id: "preview", personID: person, from: Day(date: from), to: Day(date: to))) {
            let name = model.config.name(of: person)
            let clash = model.board?.absences.contains { $0.personID == person && $0.from <= Day(date: to) && Day(date: from) <= $0.to } == true
            Section {
                if clash { Text("\(name) is already marked away for some of these days.").foregroundStyle(Color.coral) }
                else if plan.absence.changes.isEmpty && plan.absence.kitchenChanges.isEmpty && plan.uncovered.isEmpty {
                    Text("Nothing changes: \(name) has no turn due in these dates.").foregroundStyle(Color.muted)
                }
                ForEach(clash ? [] : plan.absence.changes, id: \.due) { change in
                    HStack {
                        Text(change.due.short).foregroundStyle(Color.muted)
                        Spacer()
                        Text(model.config.name(of: change.to)).fontWeight(.semibold).foregroundStyle(Color.paper)
                    }
                }
                ForEach(clash ? [] : plan.absence.kitchenChanges, id: \.due) { change in
                    HStack {
                        Label(change.due.short, systemImage: "fork.knife").foregroundStyle(Color.muted)
                        Spacer()
                        Text(change.to == BoardState.skipped ? "No cleaning, everyone's away"
                             : model.config.groups.first { $0.id == change.to }.map(model.names) ?? "—").fontWeight(.semibold).foregroundStyle(Color.paper)
                    }
                }
                ForEach(clash ? [] : plan.uncovered, id: \.self) { Text("\($0.short): nobody can swap. Agree on someone and reassign the week.").foregroundStyle(Color.coral) }
                Button("Save dates") {
                    let real = Absence(personID: person, from: plan.absence.from, to: plan.absence.to, changes: plan.absence.changes, kitchenChanges: plan.absence.kitchenChanges)
                    Task { if await model.saveAbsence(real) { dismiss() } }
                }
                .fontWeight(.bold).disabled(clash)
            } header: { Text("What changes") } footer: {
                Text("Each trash turn is swapped with the next person who can take it, and \(name) does theirs later. A kitchen group swaps only when everyone in it is away; the group that covers gets that turn back later.")
            }
        }
    }
}
