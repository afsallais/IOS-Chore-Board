import SwiftUI
import ChoreCore

@main
struct ChoreBoardApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(backend: ChoreBoardApp.backend)
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(.signal)
        }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { model.startSyncing() } else if now == .background { model.stopSyncing() }
        }
    }

    static var isDemo: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        return false
        #endif
    }

    private static var backend: BoardBackend {
        #if DEBUG
        if isDemo { return DemoBackend() }
        #endif
        let project = FirebaseProject.household
        let auth = AnonymousAuth(project: project, savedRefreshToken: UserDefaults.standard.string(forKey: "refreshToken")) {
            UserDefaults.standard.set($0, forKey: "refreshToken")
        }
        return ChoreService(db: Firestore(project: project, auth: auth))
    }
}

extension FirebaseProject {
    /// The same project as index4.html in the Trash-Removal repo.
    static let household = FirebaseProject(projectID: "trash-removal-27506", apiKey: "AIzaSyATlbBQsg6u4uLAfkq3vT9BOVpsLxz8wno")
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = RootView.firstTab

    var body: some View {
        TabView(selection: $tab) {
            BoardView().tabItem { Label("Board", systemImage: "rectangle.split.1x2.fill") }.tag(0)
            ScheduleView().tabItem { Label("Schedule", systemImage: "calendar") }.tag(1)
            PointsView().tabItem { Label("Points", systemImage: "trophy.fill") }.tag(2)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(3)
            #if DEBUG
            if tab == 4, model.board != nil {     // only for the screenshot job
                NavigationStack { HouseholdEditor(config: model.config) }.tabItem { Text("Household") }.tag(4)
            }
            #endif
        }
        .problemAlert()
        .sheet(isPresented: Binding(get: { model.needsName }, set: { _ in })) {
            WhoAreYouView().interactiveDismissDisabled()
        }
    }

    /// Lets the screenshot job open a given tab.
    private static var firstTab: Int {
        #if DEBUG
        return UserDefaults.standard.integer(forKey: "tab")
        #else
        return 0
        #endif
    }
}
