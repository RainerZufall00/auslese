import Foundation
import NaturalLanguage

public protocol Embedder: Sendable {
    /// Satz-Embeddings für mehrere Texte. `nil` für Texte, die nicht eingebettet werden können.
    func embed(_ texts: [String]) async -> [[Float]?]
}

/// On-Device-Embeddings über `NLContextualEmbedding` (Latin-Script-Modell, Mittelwert der Token-Vektoren).
///
/// Gewählt nach Vergleich mit `NLEmbedding.sentenceEmbedding(for: .german)`: Das Kontextmodell trennt Themen
/// in deutschen Texten deutlich besser und bildet Deutsch und Englisch in einen gemeinsamen Raum ab.
public actor ContextualEmbedder: Embedder {
    private var model: NLContextualEmbedding?
    private var isUnavailable = false
    private let recognizer = NLLanguageRecognizer()

    public init() {}

    public func embed(_ texts: [String]) async -> [[Float]?] {
        guard let model = await loadedModel() else { return texts.map { _ in nil } }
        return texts.map { vector(for: $0, model: model) }
    }

    /// Lädt das Modell bei Bedarf; fehlen die Assets, werden sie einmalig angefordert (Download durch das System).
    private func loadedModel() async -> NLContextualEmbedding? {
        if let model { return model }
        guard !isUnavailable, let candidate = NLContextualEmbedding(script: .latin) else {
            isUnavailable = true
            return nil
        }
        do {
            if !candidate.hasAvailableAssets {
                guard try await candidate.requestAssets() == .available else { return nil }
            }
            try candidate.load()
            model = candidate
            return candidate
        } catch {
            return nil
        }
    }

    private func vector(for text: String, model: NLContextualEmbedding) -> [Float]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        recognizer.reset()
        recognizer.processString(trimmed)
        let language = recognizer.dominantLanguage.flatMap { model.languages.contains($0) ? $0 : nil } ?? .german
        guard let result = try? model.embeddingResult(for: trimmed, language: language) else { return nil }

        var sum = [Double](repeating: 0, count: model.dimension)
        var count = 0.0
        result.enumerateTokenVectors(in: trimmed.startIndex..<trimmed.endIndex) { tokenVector, _ in
            for i in tokenVector.indices where i < sum.count { sum[i] += tokenVector[i] }
            count += 1
            return true
        }
        guard count > 0 else { return nil }
        return sum.map { Float($0 / count) }
    }
}
