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
    /// Ein Modell rechnet nacheinander; mehrere skalieren fast linear und kosten kaum Speicher
    /// (Messung 31.10.2026, Mac: 300 Texte in 4,1 s mit einem, 1,4 s mit drei Modellen, zusammen rund 35 MB).
    static let workerCount = 3

    private var workers: [Worker] = []
    private var isUnavailable = false

    public init() {}

    public func embed(_ texts: [String]) async -> [[Float]?] {
        let workers = await loadedWorkers()
        guard !workers.isEmpty else { return texts.map { _ in nil } }
        var vectors = [[Float]?](repeating: nil, count: texts.count)
        await withTaskGroup(of: [(Int, [Float]?)].self) { group in
            for (index, worker) in workers.enumerated() {
                let share = texts.enumerated().filter { $0.offset % workers.count == index }
                group.addTask { share.map { ($0.offset, worker.vector(for: $0.element)) } }
            }
            for await part in group {
                for (offset, vector) in part { vectors[offset] = vector }
            }
        }
        return vectors
    }

    /// Lädt die Modelle bei Bedarf; fehlen die Assets, werden sie einmalig angefordert (Download durch das System).
    private func loadedWorkers() async -> [Worker] {
        if !workers.isEmpty { return workers }
        guard !isUnavailable, let candidate = NLContextualEmbedding(script: .latin) else {
            isUnavailable = true
            return []
        }
        do {
            if !candidate.hasAvailableAssets {
                guard try await candidate.requestAssets() == .available else { return [] }
            }
            guard workers.isEmpty else { return workers }
            let models = (0..<Self.workerCount).compactMap { _ in NLContextualEmbedding(script: .latin) }
            for model in models { try model.load() }
            workers = models.map(Worker.init)
            return workers
        } catch {
            return []
        }
    }
}

/// Ein Modell mit eigener Spracherkennung. Das Schloss hält überlappende `embed`-Aufrufe auseinander.
private final class Worker: @unchecked Sendable {
    private let model: NLContextualEmbedding
    private let recognizer = NLLanguageRecognizer()
    private let lock = NSLock()

    init(model: NLContextualEmbedding) {
        self.model = model
    }

    func vector(for text: String) -> [Float]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return lock.withLock {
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
}
