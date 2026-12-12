import FeedCore
import Intelligence
import Storage
import SwiftUI
@preconcurrency import Translation

/// Unter „Vor Ort“: Hinweis auf die Übersetzung und die Reisehinweise des Auswärtigen Amts.
struct TravelNote: View {
    @Environment(AppModel.self) private var model
    let articles: [Article]
    let destination: Catalog.Destination?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content }
            VStack(alignment: .leading, spacing: 6) { content }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var content: some View {
        if articles.contains(where: { $0.id.map { model.translatedTitles[$0] != nil } ?? false }) {
            Label("Überschriften automatisch übersetzt", systemImage: "translate")
        }
        if let url = destination?.advisoryURL {
            Link(destination: url) {
                Label("Reise- und Sicherheitshinweise", systemImage: "exclamationmark.shield")
            }
        }
    }
}

/// Übersetzt die Überschriften unter „Vor Ort“ in die Sprache der App, eine Sprache nach der anderen.
/// Fehlt ein Sprachpaket, fragt iOS selbst, ob es geladen werden soll.
struct TravelTranslation: ViewModifier {
    @Environment(AppModel.self) private var model
    let articles: [Article]
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .task(id: articles.map(\.id)) { advance() }
            .translationTask(configuration) { session in
                await model.translateTitles(articles, session: session)
                advance()
            }
    }

    private func advance() {
        let next = model.nextTranslation(for: articles)
        if next != nil, next == configuration {
            configuration?.invalidate()
        } else {
            configuration = next
        }
    }
}

/// Nach der Reise: Die dafür abonnierten Quellen entfernen oder behalten? Entfernt wird nie von selbst.
struct TripEndedRow: View {
    @Environment(AppModel.self) private var model
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(message)
                    .font(.subheadline)
            } icon: {
                Image(systemName: "airplane.arrival")
                    .foregroundStyle(.tint)
            }

            HStack {
                Button("Quellen entfernen", role: .destructive) { finish(removingSources: true) }
                    .buttonStyle(.bordered)
                Button("Behalten") { finish(removingSources: false) }
                    .buttonStyle(.borderless)
            }
            .disabled(isWorking)
            .font(.subheadline)
        }
        .padding(.vertical, 6)
        .selectionDisabled()
    }

    private var message: String {
        let name = model.tripDestinationNames
        return String(localized: "Die Reise ist vorbei – \(name). Sollen die Quellen von dort bleiben?")
    }

    private func finish(removingSources: Bool) {
        isWorking = true
        Task {
            await model.finishTrip(removingSources: removingSources)
            isWorking = false
        }
    }
}
