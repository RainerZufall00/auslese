import Foundation
import Testing
@testable import FeedCore

/// Feed-Discovery gegen echte Adressen. Nur bei Bedarf:
/// `LIVE_FEEDS=1 swift test --filter LiveDiscoveryTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_FEEDS"] != nil))
struct LiveDiscoveryTests {
    @Test(arguments: [
        "netzpolitik.org",
        "daringfireball.net",
        "https://www.youtube.com/@Apple",
        "https://mastodon.social/@Mastodon",
        "https://bsky.app/profile/bsky.app",
        "https://www.reddit.com/r/swift/",
    ])
    func discovers(input: String) async throws {
        let feeds = try await FeedDiscovery().discover(input)
        #expect(!feeds.isEmpty)
        #expect(feeds.allSatisfy { $0.itemCount > 0 }, "\(feeds)")
    }
}
