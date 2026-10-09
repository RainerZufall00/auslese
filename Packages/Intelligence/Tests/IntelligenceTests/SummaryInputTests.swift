import Foundation
import Testing
@testable import Intelligence

struct SummaryInputTests {
    private func words(_ count: Int, prefix: String = "Wort") -> String {
        (1...count).map { "\(prefix)\($0)" }.joined(separator: " ") + "."
    }

    @Test func skipsTeasers() {
        #expect(SummaryInput.make(title: "Kurz", paragraphs: [words(60), words(40)]) == nil)
        #expect(SummaryInput.make(title: "Lang genug", paragraphs: [words(80), words(60)]) != nil)
    }

    @Test func dropsEmptyParagraphsAndTrims() throws {
        let input = try #require(SummaryInput.make(title: "  Titel ", paragraphs: ["  ", " \(words(130)) ", ""]))
        #expect(input.title == "Titel")
        #expect(input.paragraphs.count == 1)
        #expect(input.paragraphs[0].hasPrefix("Wort1 "))
    }

    @Test func dropsBoilerplate() throws {
        // So liefert der Lesemodus manche Seiten (Frankfurter Rundschau): Brotkrumen, Titel, Stand.
        let input = try #require(SummaryInput.make(title: "Bußgeld-Chaos in Kassel", paragraphs: [
            "Startseite", "Verbraucher", "Bußgeld-Chaos in Kassel", "Stand: 28.09.2026, 15:44 Uhr", words(130),
        ]))
        #expect(input.paragraphs.count == 1)
        #expect(input.paragraphs[0].hasPrefix("Wort1 "))
    }

    @Test func keepsLeadingParagraphsWithinBudget() throws {
        let paragraphs = (1...10).map { words(40, prefix: "A\($0)x") }
        let input = try #require(SummaryInput.make(title: "T", paragraphs: paragraphs, characterBudget: 1_000))
        #expect(input.characterCount <= 1_000)
        #expect(input.paragraphs.first == paragraphs.first) // Der Anfang bleibt immer erhalten.
        #expect(input.paragraphs == Array(paragraphs.prefix(input.paragraphs.count)))
    }

    @Test func cutsAnOverlongFirstParagraphAtASentence() {
        let text = "Erster Satz ist hier. " + String(repeating: "Noch ein Satz mit Inhalt. ", count: 20)
        let cut = SummaryInput.cut(text, to: 120)
        #expect(cut.count <= 120)
        #expect(cut.hasSuffix("."))
    }

    @Test func promptContainsTitleAndText() {
        let input = SummaryInput(title: "Wahl in Berlin", paragraphs: ["Absatz eins.", "Absatz zwei."])
        #expect(input.prompt == "Titel: Wahl in Berlin\n\nArtikel:\nAbsatz eins.\n\nAbsatz zwei.")
    }

    @Test func englishPromptIsLabeledInEnglish() {
        let input = SummaryInput(title: "Election in Berlin", paragraphs: ["First paragraph.", "Second paragraph."])
        #expect(input.prompt(for: .english) == "Title: Election in Berlin\n\nArticle:\nFirst paragraph.\n\nSecond paragraph.")
        #expect(input.prompt(for: .german) == input.prompt)
    }
}
