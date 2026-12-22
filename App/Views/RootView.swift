import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let error = model.databaseError {
                ContentUnavailableView {
                    Label("Deine Artikel sind gerade nicht erreichbar", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("Die Datenbank ließ sich nicht öffnen. Beende Auslese ganz und öffne die App noch einmal. Hilft das nicht, prüfe, ob auf dem Gerät Speicher frei ist. Lösche die App nicht – sonst gehen Quellen und gemerkte Artikel verloren.")
                    Text(verbatim: error)
                }
            } else if model.hasCompletedOnboarding {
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
            model.isShowingWhatsNew && model.hasCompletedOnboarding && !model.isScreenshotDemo && model.databaseError == nil
        } set: { isShowing in
            if !isShowing { model.dismissWhatsNew() }
        }
    }
}
