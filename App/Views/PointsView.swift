import SwiftUI
import ChoreCore

struct PointsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Draft?
    @State private var removing: ExtraWork?

    struct Draft: Identifiable { let id = UUID(); var work: ExtraWork? }

    private static let badges = [
        "householdHero": "🏆 Household hero", "reliable": "🌟 Reliable", "extraHands": "💪 Extra hands",
        "quickResponder": "⚡ Quick responder", "onARoll": "🔥 On a roll", "legend": "👑 Legend",
    ]

    var body: some View {
        if model.config.people.isEmpty { NoBoard() } else {
            NavigationStack {
                List {
                    Section {
                        ForEach(Array((model.board?.leaderboard ?? []).enumerated()), id: \.element.person.id) { i, row in
                            rank(i + 1, row.person, row.score)
                        }
                    } footer: {
                        Text("10 points for a finished trash week, 5 for each piece of extra work.")
                    }
                    Section {
                        Button { editing = Draft() } label: { Label("Add extra work (+5)", systemImage: "plus.circle.fill") }
                        ForEach(model.extraWork ?? []) { work in
                            row(work)
                        }
                    } header: {
                        Text("Your extra work").font(.sign(22, relativeTo: .headline)).foregroundStyle(Color.signal).textCase(nil)
                    }
                    .listRowBackground(Color.board)
                }
                .scrollContentBackground(.hidden)
                .background(Color.wall)
                .navigationTitle("Points")
                .refreshable { await model.refresh(); await model.loadExtraWork() }
                .sheet(item: $editing) { ExtraWorkSheet(work: $0.work) }
                .alert("Remove this entry?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { work in
                    Button("Remove", role: .destructive) { Task { await model.removeExtraWork(work) } }
                } message: { work in
                    Text(work.points > 0 ? "“\(work.note)” and its \(work.points) points will be removed." : "“\(work.note)” will be removed.")
                }
            }
        }
    }

    private func rank(_ place: Int, _ person: Person, _ score: Score) -> some View {
        HStack(spacing: 14) {
            Text("\(place)").font(.sign(26)).foregroundStyle(Color.muted).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(person.name).font(.headline).foregroundStyle(person.id == model.me ? Color.signal : Color.paper)
                if !score.badges.isEmpty {
                    Text(score.badges.compactMap { Self.badges[$0] }.joined(separator: "  ")).font(.caption).foregroundStyle(Color.muted)
                }
            }
            Spacer()
            Text("\(score.points)").font(.sign(28)).foregroundStyle(Color.paper).accessibilityLabel("\(score.points) points")
        }
        .listRowBackground(Color.board)
        .accessibilityElement(children: .combine)
    }

    private func row(_ work: ExtraWork) -> some View {
        Button { editing = Draft(work: work) } label: {
            HStack {
                Text(work.note).foregroundStyle(Color.paper)
                Spacer()
                Text(Day(work.date)?.short ?? work.date).font(.subheadline).foregroundStyle(Color.muted)
            }
        }
        .accessibilityHint("Edit")
        .swipeActions { Button("Remove") { removing = work }.tint(.red) }
    }
}

private struct ExtraWorkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let work: ExtraWork?
    @State private var note: String

    private let presets = ["Cleaned floor", "Cleaned counter top", "Cleaned sofa", "Cleaned kitchen", "Cleaned bathroom", "Extra trash removed"]

    init(work: ExtraWork?) {
        self.work = work
        _note = State(initialValue: work?.note ?? "")
    }

    var body: some View {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Section("What did you do?") {
                    TextField("Describe the work", text: $note, axis: .vertical)
                        .onChange(of: note) { if note.count > 300 { note = String(note.prefix(300)) } }
                }
                Section("Or pick one") {
                    ForEach(presets, id: \.self) { preset in
                        Button { note = preset } label: {
                            HStack {
                                Text(preset).foregroundStyle(Color.paper)
                                Spacer()
                                if text == preset { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            }
            .navigationTitle(work == nil ? "Add extra work" : "Edit extra work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await model.saveExtraWork(text, editing: work?.id) { dismiss() } } }
                        .disabled(text.isEmpty || model.busy.contains("work"))
                }
            }
            .alert("That didn't work", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
                Button("OK") {}
            } message: { Text(model.problem ?? "") }
        }
    }
}
