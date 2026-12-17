import UserNotifications
import ChoreCore

/// "Mark as done" buttons on duty notifications.
enum QuickActions {
    static let trash = "TRASH", kitchen = "KITCHEN"
    private static let done = "DONE"

    static func register() {
        let action = UNNotificationAction(identifier: done, title: "Mark as done", icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        UNUserNotificationCenter.current().setNotificationCategories(Set([trash, kitchen].map {
            UNNotificationCategory(identifier: $0, actions: [action], intentIdentifiers: [])
        }))
    }

    @MainActor
    static func handle(_ response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let model = AppModel.shared
        guard response.actionIdentifier == done else {
            if content.userInfo["type"] as? String == "cost_reminder" { model.show(.costs) }
            return
        }
        // Pushed alerts say "dueDate", like the web app; the phone's own reminders use the same name.
        guard let due = (content.userInfo["dueDate"] as? String).flatMap(Day.init(_:)) else { return }
        if await model.markDone(due: due, kitchen: content.categoryIdentifier == kitchen) { return }
        let failed = UNMutableNotificationContent()
        failed.title = "Couldn't mark it as done"
        failed.body = "Open Chore Board when you're online and try again."
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "failed-\(due)", content: failed, trigger: nil))
    }
}
