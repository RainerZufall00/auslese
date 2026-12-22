import Foundation
import Testing
@testable import FeedCore

struct OPMLTests {
    @Test func parsesNestedOutlinesAndSkipsDuplicates() throws {
        let opml = """
        <?xml version="1.0"?>
        <opml version="1.0">
          <body>
            <outline text="Tech">
              <outline text="heise" type="rss" xmlUrl="https://www.heise.de/rss/heise-atom.xml" htmlUrl="https://www.heise.de"/>
              <outline title="Golem" xmlURL="https://rss.golem.de/rss.php?feed=RSS2.0&amp;x=1"/>
            </outline>
            <outline text="Doppelt" xmlUrl="https://www.heise.de/rss/heise-atom.xml"/>
            <outline text="Ordner ohne Feed"/>
          </body>
        </opml>
        """
        let outlines = try OPML.parse(Data(opml.utf8))
        #expect(outlines.map(\.title) == ["heise", "Golem"])
        #expect(outlines[0].siteURL == URL(string: "https://www.heise.de"))
        #expect(outlines[1].feedURL == URL(string: "https://rss.golem.de/rss.php?feed=RSS2.0&x=1"))
    }

    @Test func roundTrip() throws {
        let original = [
            OPMLOutline(title: "A & B \"Quotes\"", feedURL: URL(string: "https://a.example/feed?x=1&y=2")!, siteURL: URL(string: "https://a.example")),
            OPMLOutline(title: "C", feedURL: URL(string: "https://c.example/rss")!),
        ]
        let exported = OPML.export(original)
        #expect(try OPML.parse(Data(exported.utf8)) == original)
    }

    /// iOS blockiert unverschlüsselte Abrufe – alte Abos mit http:// könnten sonst nie laden.
    @Test func upgradesUnencryptedFeeds() throws {
        let opml = """
        <opml version="1.0"><body>
          <outline text="Alt" xmlUrl="http://alt.example/feed"/>
          <outline text="Doppelt" xmlUrl="https://alt.example/feed"/>
          <outline text="Port" xmlUrl="http://heim.example:8080/feed"/>
          <outline text="Port 80" xmlUrl="http://achtzig.example:80/feed"/>
        </body></opml>
        """
        #expect(try OPML.parse(Data(opml.utf8)).map(\.feedURL.absoluteString)
            == ["https://alt.example/feed", "https://heim.example:8080/feed", "https://achtzig.example/feed"])
    }

    @Test func rejectsNonOPML() {
        #expect(throws: OPMLError.self) { try OPML.parse(Data("<rss></rss>".utf8)) }
        #expect(throws: OPMLError.self) { try OPML.parse(Data("kein xml".utf8)) }
    }
}

struct CatalogTests {
    /// iOS blockiert http – so ein Feed im Katalog könnte nie laden.
    @Test func shippedCatalogOnlyUsesEncryptedFeeds() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../App/Resources/catalog.json").standardized
        let catalog = try Catalog.load(from: url)
        let feeds = (catalog.interests.flatMap(\.sources) + catalog.regions.flatMap(\.sources) + catalog.destinations.flatMap(\.sources))
            .map(\.feedURL) + Array(Catalog.movedFeeds.values)
        #expect(feeds.count > 100)
        #expect(feeds.filter { $0.scheme != "https" } == [])
    }

    @Test func decodesAndDeduplicatesSources() throws {
        let json = """
        {
          "version": 1,
          "interests": [
            { "id": "tech", "title": "Tech", "symbol": "cpu", "sources": [
              { "title": "heise", "feedURL": "https://heise.example/feed", "language": "de", "role": "overview" }
            ]},
            { "id": "apple", "title": "Apple", "sources": [
              { "title": "heise", "feedURL": "https://heise.example/feed", "language": "de", "role": "overview" },
              { "title": "Mac", "feedURL": "https://mac.example/feed", "language": "de", "role": "interest" }
            ]}
          ]
        }
        """
        let catalog = try Catalog.decode(Data(json.utf8))
        #expect(catalog.interests.map(\.id) == ["tech", "apple"])
        #expect(catalog.sources(for: ["tech", "apple"]).map(\.title) == ["heise", "Mac"])
        #expect(catalog.sources(for: ["apple"]).first?.role == .overview)
        #expect(catalog.regions.isEmpty) // „regions“ ist optional
    }

    @Test func categoryAndGroups() throws {
        let json = """
        {
          "version": 1,
          "interests": [
            { "id": "tech", "title": "Tech", "group": "Technik", "sources": [
              { "title": "heise", "feedURL": "https://heise.example/feed", "language": "de", "role": "overview" }
            ]},
            { "id": "news", "title": "Nachrichten", "group": "Nachrichten", "sources": [] },
            { "id": "apple", "title": "Apple", "group": "Technik", "sources": [
              { "title": "heise", "feedURL": "https://heise.example/feed", "language": "de", "role": "overview" }
            ]}
          ],
          "regions": [
            { "id": "bw", "title": "BW", "sources": [
              { "title": "SWR", "feedURL": "https://swr.example/bw", "language": "de", "role": "interest" }
            ]}
          ]
        }
        """
        let catalog = try Catalog.decode(Data(json.utf8))
        #expect(catalog.category(forFeedURL: URL(string: "https://heise.example/feed")!) == "tech")
        #expect(catalog.category(forFeedURL: URL(string: "https://swr.example/bw")!) == Catalog.regionalCategory)
        #expect(catalog.category(forFeedURL: URL(string: "https://other.example/feed")!) == nil)
        #expect(catalog.interestGroups.map(\.title) == ["Technik", "Nachrichten"])
        #expect(catalog.interestGroups[0].interests.map(\.id) == ["tech", "apple"])
    }

    @Test func regionIncludesParentSources() throws {
        let json = """
        {
          "version": 1,
          "interests": [],
          "regions": [
            { "id": "bw", "title": "Baden-Württemberg", "sources": [
              { "title": "SWR BW", "feedURL": "https://swr.example/bw", "language": "de", "role": "interest" }
            ]},
            { "id": "stuttgart", "title": "Stuttgart", "parent": "bw", "sources": [
              { "title": "SWR Stuttgart", "feedURL": "https://swr.example/stuttgart", "language": "de", "role": "interest" }
            ]}
          ]
        }
        """
        let catalog = try Catalog.decode(Data(json.utf8))
        #expect(catalog.sources(forRegion: "stuttgart").map(\.title) == ["SWR Stuttgart", "SWR BW"])
        #expect(catalog.sources(forRegion: "bw").map(\.title) == ["SWR BW"])
        #expect(catalog.sources(forRegion: "unbekannt").isEmpty)
        #expect(catalog.topLevelRegions.map(\.id) == ["bw"])
        #expect(catalog.subregions(of: catalog.topLevelRegions[0]).map(\.id) == ["stuttgart"])
    }
}
