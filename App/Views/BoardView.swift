import SwiftUI
import ChoreCore

struct BoardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.config.people.isEmpty { NoBoard() } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    TrashPanel()
                    KitchenPanel()
                    SyncBadge()
                }
                .padding(16)
            }
            .background(Color.wall)
            .refreshable { await model.refresh() }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("Chore board")
                .font(.sign(30, relativeTo: .largeTitle)).foregroundStyle(Color.ink)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(Color.signal, in: .rect(cornerRadius: 7))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text(model.today.long).font(.subheadline).foregroundStyle(Color.muted).multilineTextAlignment(.trailing)
        }
    }
}

private struct Panel<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.board, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.frame, lineWidth: 3) }
    }
}

private struct PanelTitle: View {
    let title: String
    let detail: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.sign(30, relativeTo: .title)).foregroundStyle(Color.signal).accessibilityAddTraits(.isHeader)
            Spacer()
            Text(detail).font(.subheadline).foregroundStyle(Color.muted)
        }
    }
}

private struct DueLine: View {
    let due: Day, today: Day, done: Bool
    var body: some View {
        HStack {
            Text(due.long).font(.headline).foregroundStyle(Color.paper)
            Spacer()
            if done { Tag(text: "✓ Done", color: .go) }
            else if due - today <= 0 { Tag(text: "Due today", color: .coral) }
            else { Tag(text: due - today == 1 ? "Due tomorrow" : "Due in \(due - today) days") }
        }
    }
}

private struct LateNote: View {
    let who: String
    let markDone: () -> Void
    var body: some View {
        HStack {
            Text("\(who) didn't mark the last turn done.").font(.subheadline.weight(.semibold)).foregroundStyle(Color.coral)
            Spacer()
            Button("Mark done", action: markDone).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Color.coral.frame(width: 4) }
    }
}

private struct UpNext: View {
    let turns: [(who: String, due: Day)]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.hairline.frame(height: 1)
            ForEach(turns, id: \.due) { turn in
                HStack(alignment: .firstTextBaseline) {
                    Text(turn.who).font(.sign(20, relativeTo: .body)).foregroundStyle(Color.paper)
                    Spacer()
                    Text(turn.due.short).font(.subheadline).foregroundStyle(Color.muted)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct DoneButton: View {
    let done: Bool, busy: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(busy ? "Saving…" : done ? "Undo" : "Mark as done") }
            .buttonStyle(SignButton(color: done ? .muted : .signal, filled: !done))
            .disabled(busy)
            .sensoryFeedback(.success, trigger: done) { _, now in now }
    }
}

private struct TrashPanel: View {
    @Environment(AppModel.self) private var model
    @State private var confirmAlert = false

    var body: some View {
        let due = model.today.dueSunday
        let done = model.board?.trashDone.contains(due) == true
        let who = model.trashPerson(on: due)
        let last = due - 7

        Panel {
            PanelTitle(title: "Trash", detail: who?.id == model.me ? "Your week" : "This week")
            FlapNames(names: [who?.name ?? "—"])
            DueLine(due: due, today: model.today, done: done)
            if last >= model.config.trashStart, model.board?.trashDone.contains(last) == false, let late = model.trashPerson(on: last) {
                LateNote(who: late.name) { Task { await model.setTrashDone(true, due: last) } }
                    .disabled(model.busy.contains("trash-\(last)"))
            }
            DoneButton(done: done, busy: model.busy.contains("trash-\(due)")) {
                Task { await model.setTrashDone(!done, due: due) }
            }
            if model.board?.pendingAlertID != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Label("\(who?.name ?? "They") has been told the trash is full.", systemImage: "bell.badge.fill")
                        .font(.subheadline).foregroundStyle(Color.coral)
                    Button("Cancel the alert") { Task { await model.cancelAlert() } }
                        .buttonStyle(SignButton(color: .coral, filled: false))
                }
                .disabled(model.busy.contains("alert"))
            } else if !done {
                Button("Trash is full") { confirmAlert = true }
                    .buttonStyle(SignButton(color: .coral, filled: false))
                    .disabled(model.busy.contains("alert"))
                    .confirmationDialog("Alert \(who?.name ?? "them")?", isPresented: $confirmAlert, titleVisibility: .visible) {
                        Button("Send alert") { Task { await model.sendAlert() } }
                    } message: {
                        Text("They get a notification if they turned them on in the web app.")
                    }
            }
            UpNext(turns: (1...3).map { week in
                let day = due + week * 7
                return (model.trashPerson(on: day)?.name ?? "—", day)
            })
        }
    }
}

private struct KitchenPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let turn = model.config.kitchenTurn(on: model.today) {
            let done = model.board?.kitchenDone.contains(turn.due) == true
            Panel {
                PanelTitle(title: "Kitchen", detail: turn.group.name)
                FlapNames(names: turn.group.members.map(model.config.name(of:)))
                DueLine(due: turn.due, today: model.today, done: done)
                if let last = model.config.kitchenTurn(index: turn.index - 1), last.due >= model.config.kitchenStart,
                   model.board?.kitchenDone.contains(last.due) == false {
                    LateNote(who: model.names(last.group)) { Task { await model.setKitchenDone(true, turn: last) } }
                        .disabled(model.busy.contains("kitchen-\(last.due)"))
                }
                DoneButton(done: done, busy: model.busy.contains("kitchen-\(turn.due)")) {
                    Task { await model.setKitchenDone(!done, turn: turn) }
                }
                UpNext(turns: (1...3).compactMap { model.config.kitchenTurn(index: turn.index + $0) }.map { (model.names($0.group), $0.due) })
            }
        } else {
            Panel {
                PanelTitle(title: "Kitchen", detail: "")
                Text("No kitchen groups yet. Add them under Settings → Household.").foregroundStyle(Color.muted)
            }
        }
    }
}
