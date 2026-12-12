import AppIntents
import SwiftUI

@main
struct AusleseApp: App {
    @State private var model: AppModel
    @State private var probe: ModelProbe
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        let model = ScreenshotDemo.isActive ? ScreenshotDemo.makeModel() : AppModel.live()
        #else
        let model = AppModel.live()
        #endif
        _model = State(initialValue: model)
        let probe = ModelProbe(database: model.database)
        probe.registerProcessingTask()
        // Für die Kurzbefehl-Aktion des KI-Tests, die auch ohne sichtbares Fenster läuft.
        AppDependencyManager.shared.add(dependency: probe)
        _probe = State(initialValue: probe)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(probe)
                .onOpenURL { model.handle($0) }
                .inAppBrowserHost()
                .task { await model.observeSyncEvents() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.didBecomeActive()
                Task { await model.refreshIfNeeded() }
                Task { await model.syncIfEnabled() }
            case .background:
                model.didEnterBackground()
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(AppModel.backgroundRefreshIdentifier)) { [model] in
            await model.refreshInBackground()
        }
    }
}
