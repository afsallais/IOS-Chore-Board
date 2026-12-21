import SwiftUI
import ChoreCore

struct BoardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.config.people.isEmpty { NoBoard() } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if model.push.shouldAsk { PushInvite() }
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

struct Panel<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.board, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.frame, lineWidth: 3) }
    }
}

private struct PushInvite: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Panel {
            Text("Get an alert when the trash is full and it's your week?").font(.headline).foregroundStyle(Color.paper)
            HStack(spacing: 12) {
                Button("Not now") { model.push.dismissInvite() }.buttonStyle(SignButton(color: .muted, filled: false))
                Button("Turn on") { Task { await model.setPush(true) } }.buttonStyle(SignButton())
            }
        }
    }
}

private struct PanelTitle: View {
    let title: String
    var mine = false
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.sign(30, relativeTo: .title)).foregroundStyle(Color.accent).accessibilityAddTraits(.isHeader)
            Spacer()
            if mine { Text("Your turn").font(.subheadline).foregroundStyle(Color.muted) }
        }
    }
}

private struct DueLine: View {
    let due: Day, today: Day
    var body: some View {
        let days = due - today
        Text(days <= 0 ? "Due today" : days == 1 ? "Due tomorrow"
             : "Due \(days < 7 ? due.date.formatted(.dateTime.weekday(.wide)) : due.short), in \(days) days")
            .font(.headline).foregroundStyle(days <= 0 ? Color.coral : Color.paper)
    }
}

private struct NextLine: View {
    let who: String, due: Day
    var body: some View { Text("Next: \(who) (\(due.short))").font(.subheadline).foregroundStyle(Color.muted) }
}

/// Two buttons next to each other, or stacked when large text doesn't leave room.
private struct SideBySide<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content.lineLimit(1).minimumScaleFactor(0.8) }
            VStack(spacing: 12) { content }
        }
    }
}

private struct DoneButton: View {
    let busy: Bool
    let action: () -> Void
    var body: some View { Button(busy ? "Saving…" : "Mark as done", action: action).buttonStyle(SignButton()).disabled(busy) }
}

/// A finished duty needs no more than this.
private struct DoneRow: View {
    let title: String, who: String, busy: Bool
    let next: NextLine?
    let undo: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(Color.go).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.sign(24, relativeTo: .title2)).foregroundStyle(Color.accent).accessibilityAddTraits(.isHeader)
                Text("Done by \(who)").font(.headline).foregroundStyle(Color.paper)
                next
            }
            Spacer(minLength: 0)
            Button(action: undo) { Text(busy ? "Saving…" : "Undo").frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
                .foregroundStyle(Color.muted).accessibilityLabel("Undo \(title)").disabled(busy)
        }
    }
}

private struct TrashPanel: View {
    @Environment(AppModel.self) private var model
    @State private var confirmAlert = false

    var body: some View {
        let due = model.today.dueSunday
        let done = model.board?.trashDone.contains(due) == true
        let who = model.trashPerson(on: due)
        let busy = model.busy.contains("trash-\(due)")
        let alerted = model.board?.pendingAlertID != nil
        let next = NextLine(who: model.trashPerson(on: due + 7)?.name ?? "—", due: due + 7)

        Panel {
            if done {
                DoneRow(title: "Trash", who: who?.name ?? "—", busy: busy, next: next) { Task { await model.setTrashDone(false, due: due) } }
            } else {
                PanelTitle(title: "Trash", mine: who != nil && who?.id == model.me)
                FlapNames(names: [who?.name ?? "—"])
                DueLine(due: due, today: model.today)
            }
            if alerted {
                Label("\(who?.name ?? "They") has been told the trash is full.", systemImage: "bell.badge.fill")
                    .font(.subheadline).foregroundStyle(Color.coral)
            }
            if !done || alerted {
                SideBySide {
                    if !done { DoneButton(busy: busy) { Task { await model.setTrashDone(true, due: due) } } }
                    Button(alerted ? "Cancel the alert" : "Trash is full") {
                        if alerted { Task { await model.cancelAlert() } } else { confirmAlert = true }
                    }
                    .buttonStyle(SignButton(color: .coral, filled: false))
                    .disabled(model.busy.contains("alert"))
                }
            }
            if !done { next }
        }
        .sensoryFeedback(.success, trigger: done) { _, now in now }
        .confirmationDialog("Alert \(who?.name ?? "them")?", isPresented: $confirmAlert, titleVisibility: .visible) {
            Button("Send alert") { Task { await model.sendAlert() } }
        } message: {
            Text("They get a notification within a few minutes, if they turned alerts on.")
        }
    }
}

private struct KitchenPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let turn = model.board?.kitchenTurn(on: model.today) {
            let done = model.board?.kitchenDone.contains(turn.due) == true
            let busy = model.busy.contains("kitchen-\(turn.due)")
            let next = model.board?.kitchenTurn(index: turn.index + 1).map { NextLine(who: $0.skipped ? "nobody, everyone's away" : model.names($0.group), due: $0.due) }
            Panel {
                if turn.skipped {
                    PanelTitle(title: "Kitchen")
                    Text("Everyone's away").font(.sign(28, relativeTo: .title)).foregroundStyle(Color.paper)
                    Text("No cleaning needed this time.").font(.headline).foregroundStyle(Color.muted)
                    next
                } else if done {
                    DoneRow(title: "Kitchen", who: model.names(turn.group), busy: busy, next: next) { Task { await model.setKitchenDone(false, turn: turn) } }
                } else {
                    PanelTitle(title: "Kitchen", mine: model.me.map(turn.group.members.contains) == true)
                    Text(model.names(turn.group)).font(.sign(28, relativeTo: .title)).foregroundStyle(Color.paper)
                    if let note = model.awayNote(turn) { Label(note, systemImage: "airplane").font(.subheadline).foregroundStyle(Color.muted) }
                    if let fix = model.kitchenFixLabel(turn) {
                        Button(fix) { Task { await model.fixKitchen(turn) } }.buttonStyle(SignButton(filled: false)).disabled(busy)
                    }
                    DueLine(due: turn.due, today: model.today)
                    DoneButton(busy: busy) { Task { await model.setKitchenDone(true, turn: turn) } }
                    next
                }
            }
            .sensoryFeedback(.success, trigger: done) { _, now in now }
        } else {
            Panel {
                PanelTitle(title: "Kitchen")
                Text("No kitchen groups yet. Add them under Settings → Household.").foregroundStyle(Color.muted)
            }
        }
    }
}
