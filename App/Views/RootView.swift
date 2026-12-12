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
        .sheet(isPresented: whatsNew) {
            WhatsNewView()
        }
        .environment(\.appDesign, model.design)
        .tint(model.design.accent)
        .fontDesign(model.design == .vivid ? .rounded : .default)
    }

    /// Nach einem Update einmal „Neu in Version …“; wie auch immer das Blatt zugeht, gilt es als gesehen.
    private var whatsNew: Binding<Bool> {
        Binding {
            model.isShowingWhatsNew && model.hasCompletedOnboarding && !model.isScreenshotDemo
        } set: { isShowing in
            if !isShowing { model.dismissWhatsNew() }
        }
    }
}
