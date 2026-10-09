import Foundation
import Testing
@testable import FeedCore

struct CatalogLocalizationTests {
    static let catalog = try! Catalog.decode(Data("""
        {
          "version": 1,
          "interests": [
            {
              "id": "news", "title": "Nachrichten", "group": "Nachrichten & Gesellschaft",
              "sources": [
                { "title": "tagesschau", "feedURL": "https://a.example/feed", "language": "de", "role": "overview" },
                { "title": "BBC News", "feedURL": "https://b.example/feed", "language": "en", "role": "overview" },
                { "title": "ZEIT", "feedURL": "https://c.example/feed", "language": "de", "role": "overview" },
                { "title": "The Guardian", "feedURL": "https://d.example/feed", "language": "en", "role": "overview" }
              ]
            }
          ],
          "regions": [{ "id": "bayern", "title": "Bayern", "sources": [] }]
        }
        """.utf8))

    static let english = ["Nachrichten": "News", "Nachrichten & Gesellschaft": "News & Society", "Bayern": "Bavaria"]

    @Test func translatesTitlesGroupsAndRegions() {
        let localized = Self.catalog.localized(language: "en") { Self.english[$0] ?? $0 }
        #expect(localized.interests[0].title == "News")
        #expect(localized.interests[0].group == "News & Society")
        #expect(localized.regions[0].title == "Bavaria")
    }

    /// Im Onboarding sind die ersten Quellen vorausgewählt – die in der Sprache der App sollen vorn stehen.
    @Test func putsSourcesInAppLanguageFirstAndKeepsOrderOtherwise() {
        let english = Self.catalog.localized(language: "en") { $0 }
        #expect(english.interests[0].sources.map(\.title) == ["BBC News", "The Guardian", "tagesschau", "ZEIT"])
        let german = Self.catalog.localized(language: "de") { $0 }
        #expect(german.interests[0].sources.map(\.title) == ["tagesschau", "ZEIT", "BBC News", "The Guardian"])
    }
}
