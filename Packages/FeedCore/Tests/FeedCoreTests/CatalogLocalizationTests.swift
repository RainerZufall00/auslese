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

    /// Im Onboarding und unter „Quellen hinzufügen“ sollen Länder in der App-Sprache oben stehen;
    /// Unterregionen bleiben bei ihrem Land, sonst bleibt die Reihenfolge erhalten.
    @Test func putsRegionsInAppLanguageFirstWithTheirSubregions() throws {
        let catalog = try Catalog.decode(Data("""
            {
              "version": 1,
              "interests": [],
              "regions": [
                { "id": "by", "title": "Bayern", "sources": [
                  { "title": "BR", "feedURL": "https://by.example/feed", "language": "de", "role": "interest" } ] },
                { "id": "muenchen", "title": "München", "parent": "by", "sources": [
                  { "title": "SZ München", "feedURL": "https://m.example/feed", "language": "de", "role": "interest" } ] },
                { "id": "at", "title": "Österreich", "sources": [
                  { "title": "ORF", "feedURL": "https://at.example/feed", "language": "de", "role": "interest" } ] },
                { "id": "uk", "title": "Vereinigtes Königreich", "sources": [
                  { "title": "BBC", "feedURL": "https://uk.example/feed", "language": "en", "role": "interest" } ] },
                { "id": "london", "title": "London", "parent": "uk", "sources": [
                  { "title": "Evening Standard", "feedURL": "https://l.example/feed", "language": "en", "role": "interest" } ] },
                { "id": "us", "title": "USA", "sources": [
                  { "title": "NPR", "feedURL": "https://us.example/feed", "language": "en", "role": "interest" } ] }
              ]
            }
            """.utf8))
        let english = catalog.localized(language: "en") { $0 }
        #expect(english.regions.map(\.id) == ["uk", "london", "us", "by", "muenchen", "at"])
        #expect(english.topLevelRegions.map(\.id) == ["uk", "us", "by", "at"])
        #expect(english.subregions(of: english.regions[0]).map(\.id) == ["london"])
        let german = catalog.localized(language: "de") { $0 }
        #expect(german.regions == catalog.regions)
    }

    @Test func realCatalogShowsEnglishCountriesFirstInEnglishAndStaysUnchangedInGerman() throws {
        let catalog = try Catalog.load(from: LiveCatalogTests.catalogURL)
        #expect(catalog.localized(language: "de") { $0 }.regions == catalog.regions)
        let english = catalog.localized(language: "en") { $0 }.topLevelRegions.map(\.id)
        let uk = try #require(english.firstIndex(of: "uk"))
        let bavaria = try #require(english.firstIndex(of: "by"))
        #expect(uk < bavaria)
        #expect(english.firstIndex(of: "us")! < bavaria)
    }

    /// Urlaubsmodus: jedes Ziel einmal, mit Erdteil und mindestens einer Nachrichtenquelle außer den Reisehinweisen.
    @Test func realCatalogHasDestinationsWithSources() throws {
        let catalog = try Catalog.load(from: LiveCatalogTests.catalogURL)
        #expect(catalog.destinations.count >= 100)
        #expect(Set(catalog.destinations.map(\.id)).count == catalog.destinations.count)
        for destination in catalog.destinations {
            #expect(destination.id.count == 2 && destination.id == destination.id.lowercased())
            #expect(destination.sources.contains { !$0.feedURL.absoluteString.contains("gov.uk") }, "\(destination.id)")
            #expect(Set(destination.sources.map(\.feedURL)).count == destination.sources.count, "\(destination.id)")
        }
        let spain = try #require(catalog.destination(id: "es"))
        #expect(spain.advisoryURL?.absoluteString == "https://www.auswaertiges-amt.de/de/service/laender/-/210534")
        #expect(spain.name(in: Locale(identifier: "de_DE")) == "Spanien")
        let english = catalog.localized(language: "en") { $0 == "Asien" ? "Asia" : $0 }
        #expect(english.destinationGroups().contains { $0.title == "Asia" })
    }
}
