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
        AppModel.current = model
        model.registerPreparationTask()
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
                .environment(\.appDesign, model.design) // außen, damit auch der Browser sie kennt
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
