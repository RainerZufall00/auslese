import SwiftUI

@main
struct AusleseApp: App {
    @State private var model: AppModel
    @State private var probe: ModelProbe
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel.live()
        _model = State(initialValue: model)
        let probe = ModelProbe(database: model.database)
        probe.registerProcessingTask()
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
