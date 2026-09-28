import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.hasCompletedOnboarding {
                MainView()
            } else {
                OnboardingView()
            }
        }
        .environment(\.appDesign, model.design)
        .tint(model.design.accent)
        .fontDesign(model.design == .vivid ? .rounded : .default)
    }
}
