import Foundation
import Testing
@testable import FeedCore

struct FeedDiscoveryTests {
    @Test(arguments: [
        ("heise.de", "https://heise.de"),
        ("  https://example.com/blog ", "https://example.com/blog"),
        ("feed://example.com/rss", "https://example.com/rss"),
        ("http://example.com/rss", "https://example.com/rss"),
    ])
    func normalizesInput(input: String, expected: String) {
        #expect(FeedDiscovery.normalizedURL(from: input) == URL(string: expected))
    }

    @Test(arguments: ["", "kein link", "ftp://example.com", "localhost"])
    func rejectsInvalidInput(input: String) {
        #expect(FeedDiscovery.normalizedURL(from: input) == nil)
    }

    @Test(arguments: [
        ("https://www.youtube.com/channel/UC123", "https://www.youtube.com/feeds/videos.xml?channel_id=UC123"),
        ("https://www.youtube.com/playlist?list=PL9", "https://www.youtube.com/feeds/videos.xml?playlist_id=PL9"),
        ("https://old.reddit.com/r/selfhosted/", "https://www.reddit.com/r/selfhosted/.rss"),
        ("https://bsky.app/profile/alice.bsky.social", "https://bsky.app/profile/alice.bsky.social/rss"),
        ("https://mastodon.social/@Gargron", "https://mastodon.social/@Gargron.rss"),
    ])
    func mapsPlatforms(input: String, expected: String) {
        #expect(FeedDiscovery.platformFeedURLs(for: URL(string: input)!) == [URL(string: expected)!])
    }

    /// Früher stürzte die App hier ab: Der Host verliert seine Klammern und ergibt keine gültige Adresse mehr.
    @Test func oddHostsDoNotCrash() {
        #expect(FeedDiscovery.platformFeedURLs(for: URL(string: "https://[::1.2]/@a")!).isEmpty)
    }

    @Test func findsAlternateLinksButSkipsComments() {
        let links = FeedDiscovery.alternateFeedLinks(in: Fixtures.html, baseURL: URL(string: "https://site.example/blog/")!)
        #expect(links == [URL(string: "https://site.example/feed/")!, URL(string: "https://site.example/atom.xml")!])
    }

    @Test func discoversViaHTML() async throws {
        let http = MockHTTPClient([
            "https://site.example": .init(body: Fixtures.html),
            "https://site.example/feed/": .init(body: Fixtures.rss),
        ])
        let feeds = try await FeedDiscovery(http: http).discover("site.example")
        #expect(feeds.map(\.feedURL) == [URL(string: "https://site.example/feed/")!])
        #expect(feeds.first?.title == "Beispiel News")
        #expect(feeds.first?.itemCount == 2)
    }

    @Test func acceptsDirectFeedURL() async throws {
        let http = MockHTTPClient(["https://blog.example/feed.atom": .init(body: Fixtures.atom)])
        let feeds = try await FeedDiscovery(http: http).discover("https://blog.example/feed.atom")
        #expect(feeds.first?.title == "Beispiel Blog")
    }

    @Test func fallsBackToCommonPaths() async throws {
        let http = MockHTTPClient([
            "https://plain.example": .init(body: "<html><head></head></html>"),
            "https://plain.example/index.xml": .init(body: Fixtures.rss),
        ])
        let feeds = try await FeedDiscovery(http: http).discover("plain.example")
        #expect(feeds.map(\.feedURL) == [URL(string: "https://plain.example/index.xml")!])
    }

    @Test func reportsWhenNothingIsFound() async {
        let http = MockHTTPClient(["https://empty.example": .init(body: "<html></html>")])
        await #expect(throws: FeedDiscoveryError.noFeedFound) {
            try await FeedDiscovery(http: http).discover("empty.example")
        }
    }
}
