import SwiftUI
import UserNotifications
import FirebaseCore
import FirebaseMessaging
import ChoreCore

/// "Trash is full" alerts and cost reminders sent by the household, delivered through Firebase Cloud Messaging.
/// Firebase's SDK is used only to get this phone's push token.
@MainActor @Observable
final class Push {
    static let shared = Push()
    static let needsTestFlight = "Alerts only work in the TestFlight version of the app."

    private(set) var isOn = UserDefaults.standard.bool(forKey: "pushOn")
    private(set) var token: String?
    private(set) var problem: String?
    private var asked = UserDefaults.standard.bool(forKey: "pushAsked")
    private var registration = UserDefaults.standard.string(forKey: "pushRegistration")
    @ObservationIgnored var onToken: () -> Void = {}

    /// False when the build has no GoogleService-Info.plist, so there is no push project to talk to.
    private(set) var isAvailable = false

    var shouldAsk: Bool { isAvailable && !isOn && !asked }
    var isRegistered: Bool { registration != nil && registeredToken == token }
    var registeredToken: String? { UserDefaults.standard.string(forKey: "pushToken") }

    func start() {
        guard !ChoreBoardApp.isDemo, Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil else { return }
        FirebaseApp.configure()
        isAvailable = true
        if isOn { UIApplication.shared.registerForRemoteNotifications() }
    }

    /// Returns false when iOS has notifications switched off for the app.
    func turnOn() async -> Bool {
        dismissInvite()
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard allowed else {
            problem = "Allow notifications for Chore Board in iOS Settings, then try again."
            return false
        }
        isOn = true
        problem = nil
        UserDefaults.standard.set(true, forKey: "pushOn")
        UIApplication.shared.registerForRemoteNotifications()
        return true
    }

    func turnOff() {
        isOn = false
        problem = nil
        registration = nil
        for key in ["pushOn", "pushRegistration", "pushToken"] { UserDefaults.standard.removeObject(forKey: key) }
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    func dismissInvite() {
        asked = true
        UserDefaults.standard.set(true, forKey: "pushAsked")
    }

    func received(apnsToken: Data) async {
        guard isAvailable else { return }
        Messaging.messaging().apnsToken = apnsToken
        do { received(token: try await Messaging.messaging().token()) }
        catch { failed("Firebase didn't accept this phone: \(error.localizedDescription)") }
    }

    func received(token: String) {
        self.token = token
        onToken()
    }

    func failed(_ why: String) { problem = why }

    func needsRegistering(_ person: Person) -> Bool { registration != key(person) }

    func registered(_ person: Person) {
        problem = nil
        registration = key(person)
        UserDefaults.standard.set(registration, forKey: "pushRegistration")
        UserDefaults.standard.set(token, forKey: "pushToken")
    }

    private func key(_ person: Person) -> String { "\(token ?? "")|\(person.id)|\(person.name)" }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        QuickActions.register()
        Push.shared.start()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await Push.shared.received(apnsToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // 3000: the app was signed without the push permission, as with Sideloadly and a free Apple ID.
        Push.shared.failed((error as NSError).code == 3000 ? Push.needsTestFlight : error.localizedDescription)
    }

    /// A tap on a notification or on its button.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await QuickActions.handle(response)
    }

    /// Show alerts even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}
