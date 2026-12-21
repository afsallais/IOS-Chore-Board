import SwiftUI
import ChoreCore

struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var pastWeeks = 4
    @State private var selected: Week?
    @State private var showAway = false

    struct Week: Identifiable { let due: Day; var id: Int { due.number } }

    var body: some View {
        if model.config.people.isEmpty { NoBoard() } else {
            NavigationStack {
                List {
                    Button("Show earlier weeks") { pastWeeks += 12 }.listRowBackground(Color.wall)
                    ForEach(months, id: \.title) { month in
                        Section {
                            ForEach(month.weeks) { week in
                                Button { selected = week } label: { WeekRow(due: week.due) }
                                    .listRowBackground(week.due == model.today.dueSunday ? Color.frame : Color.board)
                            }
                        } header: {
                            Text(month.title).font(.sign(22, relativeTo: .headline)).foregroundStyle(Color.accent).textCase(nil)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.wall)
                .navigationTitle("Schedule")
                .toolbar { Button("Away", systemImage: "airplane") { showAway = true }.labelStyle(.titleAndIcon) }
                .sheet(isPresented: $showAway) { AwayView() }
                .refreshable { await model.refresh() }
                .sheet(item: $selected) { WeekSheet(due: $0.due).presentationDetents([.medium, .large]) }
            }
        }
    }

    private var months: [(title: String, weeks: [Week])] {
        let all = (-pastWeeks...26).map { Week(due: model.today.dueSunday + $0 * 7) }
        var out: [(title: String, weeks: [Week])] = []
        for week in all {
            let title = week.due.date.formatted(.dateTime.month(.wide).year())
            if out.last?.title == title { out[out.count - 1].weeks.append(week) } else { out.append((title, [week])) }
        }
        return out
    }
}

private struct WeekRow: View {
    @Environment(AppModel.self) private var model
    let due: Day

    var body: some View {
        let turn = model.board?.kitchenTurn(on: due).flatMap { $0.due == due ? $0 : nil }
        let person = model.trashPerson(on: due)
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text("\(due.civil.day)").font(.sign(28)).foregroundStyle(Color.paper)
                Text("Sun").font(.caption).foregroundStyle(Color.muted)
            }
            .frame(width: 40)
            VStack(alignment: .leading, spacing: 4) {
                line("trash.fill", person?.name ?? "—", done: model.board?.trashDone.contains(due) == true,
                     mine: person?.id == model.me, swapped: model.board?.override(on: due) != nil)
                if let turn {
                    line("fork.knife", turn.skipped ? "No cleaning, everyone's away" : model.names(turn.group), done: model.board?.kitchenDone.contains(due) == true,
                         mine: !turn.skipped && turn.group.members.contains(model.me ?? -1), swapped: model.board?.kitchenAssigned[due] != nil)
                    if let note = model.awayNote(turn) { Text(note).font(.caption).foregroundStyle(Color.muted).padding(.leading, 24) }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.muted)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func line(_ icon: String, _ text: String, done: Bool, mine: Bool, swapped: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.caption).foregroundStyle(Color.muted).frame(width: 16)
            Text(text).fontWeight(mine ? .bold : .regular).foregroundStyle(mine ? Color.accent : Color.paper)
            if swapped { Image(systemName: "arrow.left.arrow.right").font(.caption).foregroundStyle(Color.muted).accessibilityLabel("reassigned") }
            if done { Image(systemName: "checkmark.circle.fill").font(.subheadline).foregroundStyle(Color.go).accessibilityLabel("done") }
        }
    }
}

private struct WeekSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let due: Day

    var body: some View {
        let person = model.trashPerson(on: due)
        NavigationStack {
            Form {
                Section("Trash") {
                    Picker("On duty", selection: Binding(
                        get: { model.board?.override(on: due) },
                        set: { id in Task { await model.reassign(due: due, to: model.config.people.first { $0.id == id }) } }
                    )) {
                        Text("Rotation (\(model.config.rotationPerson(on: due).map(model.config.name(of:)) ?? "—"))").tag(Int?.none)
                        ForEach(model.config.people) { Text($0.name).tag(Int?.some($0.id)) }
                    }
                    .disabled(model.busy.contains("reassign-\(due)") || model.board?.trashDone.contains(due) == true)
                    Toggle("Done by \(person?.name ?? "—")", isOn: Binding(
                        get: { model.board?.trashDone.contains(due) == true },
                        set: { on in Task { await model.setTrashDone(on, due: due) } }
                    ))
                    .disabled(model.busy.contains("trash-\(due)"))
                }
                if let turn = model.board?.kitchenTurn(on: due), turn.due == due {
                    if turn.skipped {
                        Section("Kitchen") { Text("Everyone's away, so there's no cleaning this time.") }
                    } else {
                        Section("Kitchen: \(turn.group.name)") {
                            Toggle("Done by \(model.names(turn.group))", isOn: Binding(
                                get: { model.board?.kitchenDone.contains(due) == true },
                                set: { on in Task { await model.setKitchenDone(on, turn: turn) } }
                            ))
                            .disabled(model.busy.contains("kitchen-\(due)"))
                            if let note = model.awayNote(turn) { Text(note).foregroundStyle(Color.muted) }
                            if let fix = model.kitchenFixLabel(turn) {
                                Button(fix) { Task { await model.fixKitchen(turn) } }.disabled(model.busy.contains("kitchen-\(due)"))
                            }
                        }
                    }
                }
            }
            .navigationTitle(due.long)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
            .problemAlert()
        }
    }
}
