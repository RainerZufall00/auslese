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

    @Test func failuresFromTheStreamPassThrough() async {
        let refusal = SummaryFailure.refusal("I'm sorry, but I can't help with that.")
        #expect(await FoundationModelSummarizer.failure(for: refusal) as? SummaryFailure == refusal)
        #expect(FoundationModelSummarizer.shouldRetry(after: refusal))
        #expect(!FoundationModelSummarizer.shouldRetry(after: SummaryFailure.rateLimited))
        #expect(refusal.label == "Abgelehnt: „I'm sorry, but I can't help with that.“")
    }

    // So kam es am 10.10.2026 auf macOS 26.6 tatsächlich vor.
    @Test func dropsHeadlinesAndPreambles() {
        #expect(FoundationModelSummarizer.cleaned(
            "**Isaias strengthens to become first Atlantic hurricane**\n\nIsaias has become the first hurricane.", isComplete: true
        ) == "Isaias has become the first hurricane.")
        #expect(FoundationModelSummarizer.cleaned(
            "Here is a summary of the article:\n\nRussian attacks on Ukraine continue.", isComplete: true
        ) == "Russian attacks on Ukraine continue.")
        #expect(FoundationModelSummarizer.cleaned(
            "# Mehrere Tote in Saporischschja\nBei russischen Angriffen sind mindestens 20 Menschen gestorben.", isComplete: true
        ) == "Bei russischen Angriffen sind mindestens 20 Menschen gestorben.")
    }

    @Test func removesMarkdownButKeepsSentences() {
        #expect(FoundationModelSummarizer.cleaned(
            "**Hurrikan Isaias** hat sich zum ersten Hurrikan der Saison entwickelt. Die **Behörden** warnen.", isComplete: true
        ) == "Hurrikan Isaias hat sich zum ersten Hurrikan der Saison entwickelt. Die Behörden warnen.")
        #expect(FoundationModelSummarizer.cleaned("Der Test vergleicht zwei Fernseher.\n\n*   Der LG ist hell.", isComplete: true)
            == "Der Test vergleicht zwei Fernseher.\n\nDer LG ist hell.")
        #expect(FoundationModelSummarizer.cleaned("Hier sind mindestens 20 Menschen gestorben.", isComplete: true)
            == "Hier sind mindestens 20 Menschen gestorben.")
    }

    @Test func holdsBackAnUnfinishedHeadline() {
        #expect(FoundationModelSummarizer.cleaned("**Isaias strengthens to bec") == "")
        #expect(FoundationModelSummarizer.cleaned("Here is a summary of the") == "")
        #expect(FoundationModelSummarizer.cleaned("**Isaias strengthens**\n\nIsaias has") == "Isaias has")
        #expect(FoundationModelSummarizer.cleaned("Russian glide bombs killed") == "Russian glide bombs killed")
    }
}
