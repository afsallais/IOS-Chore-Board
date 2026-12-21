import SwiftUI
import ChoreCore

/// What the widget shows. Also drawn in the app's debug gallery, so the build can photograph it.
struct WidgetBoard: View {
    enum Size { case small, medium }
    let board: BoardState?
    let today: Day
    let size: Size

    var body: some View {
        if let board, let who = board.trashPerson(on: today).map(board.config.name(of:)) {
            let due = today.dueSunday
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    heading("Trash", "trash.fill")
                    Text(who).font(.sign(34)).foregroundStyle(Color.paper).lineLimit(1).minimumScaleFactor(0.5)
                    status(due: due, done: board.trashDone.contains(due))
                    Spacer(minLength: 0)
                    if let next = board.trashPerson(on: due + 7).map(board.config.name(of:)) {
                        Text("Next: \(next)").font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if size == .medium {
                    Color.hairline.frame(width: 1)
                    VStack(alignment: .leading, spacing: 4) {
                        heading("Kitchen", "fork.knife")
                        if let turn = board.kitchenTurn(on: today), turn.skipped {
                            Text("Everyone's away").font(.sign(20)).foregroundStyle(Color.paper).lineLimit(2).minimumScaleFactor(0.6)
                        } else if let turn = board.kitchenTurn(on: today) {
                            Text(turn.group.members.map(board.config.name(of:)).joined(separator: " & "))
                                .font(.sign(24)).foregroundStyle(Color.paper).lineLimit(2).minimumScaleFactor(0.6)
                            status(due: turn.due, done: board.kitchenDone.contains(turn.due))
                        } else { Text("No groups yet").font(.caption).foregroundStyle(Color.muted) }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "trash.fill").foregroundStyle(Color.accent)
                Text("Open Chore Board once while online").font(.caption).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func heading(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.sign(17, relativeTo: .headline)).foregroundStyle(Color.accent).labelStyle(.titleAndIcon)
    }

    private func status(due: Day, done: Bool) -> some View {
        Text(Self.status(due: due, today: today, done: done))
            .font(.sign(15, relativeTo: .subheadline)).foregroundStyle(Color.ink).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(done ? Color.goFill : due <= today ? Color.coralFill : Color.signal, in: .rect(cornerRadius: 4))
    }

    static func status(due: Day, today: Day, done: Bool) -> String {
        if done { return "✓ Done" }
        return switch due - today { case ...0: "Due today"; case 1: "Due tomorrow"; case let days: "Due in \(days) days" }
    }
}
