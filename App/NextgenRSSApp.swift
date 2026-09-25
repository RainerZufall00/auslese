import SwiftUI

@main
struct NextgenRSSApp: App {
    @State private var model = AppModel.live()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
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
