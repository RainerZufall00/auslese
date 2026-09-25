import Foundation
import NaturalLanguage
import Testing
@testable import Intelligence

/// Prüft das echte On-Device-Modell. Läuft nur, wenn die Modell-Assets lokal vorhanden sind.
@Suite(.enabled(if: NLContextualEmbedding(script: .latin)?.hasAvailableAssets == true))
struct EmbedderTests {
    @Test func separatesTopicsAcrossLanguages() async throws {
        let texts = [
            "Nextcloud auf dem Raspberry Pi: So betreibst du deine eigene Cloud im Heimnetz",
            "Self-hosting your own cloud with Nextcloud on a home server",
            "Bundesliga: VfB Stuttgart gewinnt gegen Bayern München mit 2:1",
            "Bundestag beschließt neues Heizungsgesetz nach langer Debatte",
            "Rezept: Schwäbische Maultaschen selbst gemacht",
        ]
        let raw = await ContextualEmbedder().embed(texts)
        let vectors = try raw.map { try #require($0) }
        let mean = VectorMath.mean(vectors)
        let centered = vectors.map { VectorMath.centered($0, mean: mean) }
        let crossLanguage = VectorMath.dot(centered[0], centered[1])
        for other in 2..<centered.count {
            #expect(crossLanguage > VectorMath.dot(centered[0], centered[other]))
        }
    }

    @Test func emptyTextHasNoVector() async {
        #expect(await ContextualEmbedder().embed(["   "]) == [nil])
    }
}
