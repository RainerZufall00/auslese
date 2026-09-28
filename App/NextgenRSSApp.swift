import SwiftUI

@main
struct NextgenRSSApp: App {
    @State private var model: AppModel
    #if DEBUG
    @State private var probe: ModelProbe
    #endif
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel.live()
        _model = State(initialValue: model)
        #if DEBUG
        let probe = ModelProbe(database: model.database)
        probe.registerProcessingTask()
        _probe = State(initialValue: probe)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                #if DEBUG
                .environment(probe)
                #endif
                .onOpenURL { model.handle($0) }
                .inAppBrowserHost()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await model.refreshIfNeeded() }
            case .background:
                model.scheduleBackgroundRefresh()
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(AppModel.backgroundRefreshIdentifier)) { [model] in
            await model.refreshInBackground()
        }
    }
}
