import Storage
import SwiftUI

/// Ein Aufräum-Vorschlag mit Ein-Tipp-Aktionen. Die App schlägt vor, der Nutzer entscheidet.
struct HygieneSuggestionRow: View {
    @Environment(AppModel.self) private var model
    let item: HygieneSuggestionItem
    @State private var isWorking = false
    @State private var isConfirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(message)
                    .font(.subheadline)
            } icon: {
                Image(systemName: "sparkles")
                    .foregroundStyle(.tint)
            }

            HStack {
                Button(acceptTitle, role: isDestructive ? .destructive : nil) {
                    accept()
                }
                .buttonStyle(.bordered)
                Button(keepTitle) {
                    resolve(accept: false)
                }
                .buttonStyle(.borderless)
            }
            .disabled(isWorking)
            .font(.subheadline)
        }
        .padding(.vertical, 6)
        .selectionDisabled()
        .confirmationDialog("\(title) entfolgen?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button(acceptTitle, role: .destructive) { resolve(accept: true) }
        } message: {
            Text("Die Artikel dieser Quelle werden entfernt. Gemerkte Artikel gehen dabei ebenfalls verloren.")
        }
    }

    private var title: String { item.source.title }

    private var message: LocalizedStringKey {
        switch item.hygieneSuggestion.kind {
        case .unfollow: "Du siehst oft Artikel von \(title), öffnest aber keine. Entfolgen?"
        case .highlightsOnly: "\(title) liefert viele Artikel, die du selten liest. Nur noch Highlights zeigen?"
        case .remove: "\(title) hat lange nichts Neues veröffentlicht oder ist nicht mehr erreichbar. Entfernen?"
        case .reviewOverview: "Du liest \(title) kaum noch. Als Überblick behalten oder entfolgen?"
        }
    }

    private var acceptTitle: LocalizedStringKey {
        switch item.hygieneSuggestion.kind {
        case .unfollow, .reviewOverview: "Entfolgen"
        case .highlightsOnly: "Nur Highlights"
        case .remove: "Entfernen"
        }
    }

    private var keepTitle: LocalizedStringKey {
        item.hygieneSuggestion.kind == .reviewOverview ? "Als Überblick behalten" : "Behalten"
    }

    private var isDestructive: Bool {
        item.hygieneSuggestion.kind != .highlightsOnly
    }

    /// Mit der Quelle verschwinden auch ihre gemerkten Artikel – gibt es welche, wird vorher gefragt.
    private func accept() {
        guard isDestructive, let id = item.source.id else { return resolve(accept: true) }
        Task {
            let saved = try? await model.database.savedArticleCount(sourceIDs: [id])
            if saved == 0 { resolve(accept: true) } else { isConfirming = true }
        }
    }

    private func resolve(accept: Bool) {
        isWorking = true
        Task {
            await model.resolve(item, accept: accept)
            isWorking = false
        }
    }
}
