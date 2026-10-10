import Testing
@testable import Intelligence

struct SummaryRefusalTests {
    @Test func detectsRefusals() {
        #expect(FoundationModelSummarizer.isRefusal("I'm sorry, but I can't help with that request."))
        #expect(FoundationModelSummarizer.isRefusal("I\u{2019}m sorry, but I can\u{2019}t assist with that."))
        #expect(FoundationModelSummarizer.isRefusal("  I cannot summarize this content."))
        #expect(FoundationModelSummarizer.isRefusal("Es tut mir leid, aber dabei kann ich nicht helfen."))
        #expect(FoundationModelSummarizer.isRefusal("Ich kann diesen Text nicht zusammenfassen."))
        #expect(FoundationModelSummarizer.isRefusal("Leider kann ich diese Anfrage nicht bearbeiten."))
    }

    @Test func acceptsSummaries() {
        #expect(!FoundationModelSummarizer.isRefusal(
            "Bei einem Angriff auf ein Wohnviertel in Charkiw sind nach Behördenangaben mindestens zwölf Menschen getötet worden."
        ))
        #expect(!FoundationModelSummarizer.isRefusal(
            "Police arrested a suspect after a shooting at a shopping centre left three people injured."
        ))
        #expect(!FoundationModelSummarizer.isRefusal(
            "Ich-Erzähler und Kriegsberichte stehen im Mittelpunkt des neuen Romans von Daniel Kehlmann."
        ))
        #expect(!FoundationModelSummarizer.isRefusal("Unfortunately, it took rescuers six hours to reach the village after the landslide."))
        #expect(!FoundationModelSummarizer.isRefusal("Sorrylands, a new indie game, tells the story of a family after a war."))
        #expect(!FoundationModelSummarizer.isRefusal(""))
    }

    @Test func failuresFromTheStreamPassThrough() {
        let refusal = SummaryFailure.refusal("I'm sorry, but I can't help with that.")
        #expect(FoundationModelSummarizer.failure(for: refusal) as? SummaryFailure == refusal)
        #expect(refusal.label == "Abgelehnt: „I'm sorry, but I can't help with that.“")
    }
}
