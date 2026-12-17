import SwiftUI
import ChoreCore

@main
struct ChoreBoardApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = Appearance.system
    private let model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(appearance.scheme)
                .tint(.accent)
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

    static var backend: BoardBackend {
        #if DEBUG
        if isDemo { return DemoBackend() }
        #endif
        return ChoreService.household()
    }
}

enum Appearance: String, CaseIterable {
    case system = "Match iPhone", light = "Light", dark = "Dark"
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            BoardView().tabItem { Label("Board", systemImage: "rectangle.split.1x2.fill") }.tag(AppModel.Tab.board)
            ScheduleView().tabItem { Label("Schedule", systemImage: "calendar") }.tag(AppModel.Tab.schedule)
            SharedView().tabItem { Label("Shared", systemImage: "cart.fill") }.tag(AppModel.Tab.shared)
            PointsView().tabItem { Label("Points", systemImage: "trophy.fill") }.tag(AppModel.Tab.points)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(AppModel.Tab.settings)
        }
        .problemAlert()
        .sheet(isPresented: Binding(get: { model.needsName }, set: { _ in })) {
            WhoAreYouView().interactiveDismissDisabled()
        }
        #if DEBUG
        .overlay { if let name = UserDefaults.standard.string(forKey: "screen"), model.board != nil { DebugScreen(name: name) } }
        #endif
    }
}
