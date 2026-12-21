import SwiftUI
import UserNotifications
import ChoreCore

/// Reminders the phone schedules for itself. The app plans your own duty days
/// ahead each time it syncs.
@MainActor @Observable
final class Reminders {
    private(set) var isOn = UserDefaults.standard.bool(forKey: "remindersOn")
    /// Minutes after midnight.
    var minutes = UserDefaults.standard.object(forKey: "reminderMinutes") as? Int ?? 18 * 60 {
        didSet { UserDefaults.standard.set(minutes, forKey: "reminderMinutes") }
    }
    private var planned: [UNNotificationRequest] = []

    /// Returns false when iOS has notifications switched off for the app.
    func turn(on: Bool) async -> Bool {
        if on {
            let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            guard allowed else { return false }
        }
        isOn = on
        planned = []
        UserDefaults.standard.set(on, forKey: "remindersOn")
        if !on { UNUserNotificationCenter.current().removeAllPendingNotificationRequests() }
        return true
    }

    func schedule(board: BoardState, me: Int, today: Day) {
        guard isOn else { return }
        var requests: [UNNotificationRequest] = []
        for week in 0..<26 {
            let due = today.dueSunday + week * 7
            if board.trashPerson(on: due) == me, !board.trashDone.contains(due) {
                requests.append(request("trash-\(due)", on: due, category: QuickActions.trash, title: "Trash is due today", body: "It's your week. Take it out, then mark it done."))
            }
            if let turn = board.kitchenTurn(on: due), turn.due == due, !turn.skipped, turn.group.members.contains(me), !board.kitchenDone.contains(due), !board.isAway(me, on: due) {
                requests.append(request("kitchen-\(due)", on: due, category: QuickActions.kitchen, title: "Kitchen cleaning is due today", body: "\(turn.group.name) is on duty."))
            }
        }
        guard requests != planned else { return }
        planned = requests
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        for r in requests { center.add(r) }
    }

    private func request(_ id: String, on day: Day, category: String, title: String, body: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["dueDate": day.description]
        let c = day.civil
        let when = DateComponents(year: c.year, month: c.month, day: c.day, hour: minutes / 60, minute: minutes % 60)
        return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
    }
}
