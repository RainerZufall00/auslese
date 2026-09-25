import Foundation
import Testing
@testable import FeedCore

struct ContentFlagsTests {
    /// Titel und Kategorien aus echten Feeds.
    @Test(arguments: [
        ("Anzeige: Microsoft 365 Security für sichere Arbeitsumgebungen", [String](), nil as String?),
        ("[Sponsor] Mux: Turn Your Video Into Context", [], nil),
        ("Sponsored: Essential Developer", [], nil),
        ("Deals: 24GB M5 MacBook Air $150 off", ["News"], nil),
        ("AirPods Pro 3 on Sale for $199 This Week on Amazon", ["Deals", "Featured"], nil),
        ("Superdealer", [], "https://www.mopo.de/mopo-marktplatz/superdealer"),
        ("Top 10: Der beste Over-Ear-Kopfhörer im Test", [], "https://www.heise.de/bestenlisten/testsieger/top-10-kopfhoerer"),
    ])
    func detectsAdvertising(title: String, categories: [String], url: String?) {
        #expect(ContentFlags.detect(title: title, categories: categories, url: url.flatMap(URL.init(string:))).isSponsored)
    }

    @Test(arguments: [
        ("Werbung statt Spielen: Microsoft-Patent stoppt Spiele für Reklame", ["Gaming"]),
        ("Zu viele identische Stimmzettel: BIG-Partei erstattet Anzeige", [String]()),
        ("1,2-Mrd.-Euro-Deal: Schneider Electric greift nach Shelly", ["Smart Home"]),
        ("Strategische Partnerschaft geplant", []),
    ])
    func newsAboutAdvertisingIsNotAdvertising(title: String, categories: [String]) {
        #expect(!ContentFlags.detect(title: title, categories: categories).isSponsored)
    }

    @Test(arguments: [
        ("heise+ | E-Auto vs. Verbrenner: So teuer ist Ihr neuer Wagen wirklich", [String]()),
        ("(g+) Muse: Ich habe mich dem KI-Agenten von Meta anvertraut", []),
        ("[GA+] Sperrung der Nordbrücke: Warum die Maßnahmen …", ["Bonn"]),
        ("Plus - Steam Sale - Diese Woche lohnt er sich", []),
        ("Nikkei, Yen, Hang Seng: Asiens Börsen trotzen", ["Marktberichte", "H_PLUS"]),
        ("Welt+: Die große Analyse", []),
    ])
    func detectsPaywalls(title: String, categories: [String]) {
        #expect(ContentFlags.detect(title: title, categories: categories).isPaywalled)
    }

    @Test(arguments: [
        "Disney+ and Hulu just increased prices",
        "Disney+: Preise steigen erneut",
        "C++: Neuer Standard verabschiedet",
        "Kühne+Nagel will sich mit Rolle in Nazi-Zeit befassen",
        "Trump auf Schmusekurs mit Xi + ein wildes Klopp-Debüt",
        "Tennis-Forum+: Saison 2026",
    ])
    func plusInOrdinaryTitlesIsNotAPaywall(title: String) {
        #expect(!ContentFlags.detect(title: title).isPaywalled)
    }

    @Test func parserSetsFlags() throws {
        let rss = """
        <?xml version="1.0"?>
        <rss version="2.0"><channel><title>T</title>
        <item><title>Anzeige: Günstiger Fernseher</title><link>https://x.example/1</link></item>
        <item><title>heise+ | Großer Test</title><link>https://x.example/2</link></item>
        <item><title>Normale Meldung</title><link>https://x.example/3</link><category>Politik</category></item>
        </channel></rss>
        """
        let items = try FeedParser.parse(Data(rss.utf8), feedURL: URL(string: "https://x.example/feed")!).items
        #expect(items.map(\.flags) == [
            ContentFlags(isSponsored: true),
            ContentFlags(isPaywalled: true),
            ContentFlags(),
        ])
    }
}

struct PaywallDetectorTests {
    @Test func readsSchemaOrgFlag() {
        #expect(PaywallDetector.isAccessibleForFree(html: #"{"@type":"NewsArticle","isAccessibleForFree":false}"#) == false)
        #expect(PaywallDetector.isAccessibleForFree(html: #"{"isAccessibleForFree": "False"}"#) == false)
        #expect(PaywallDetector.isAccessibleForFree(html: #"{"isAccessibleForFree":true}"#) == true)
        #expect(PaywallDetector.isAccessibleForFree(html: "<html><p>Nichts</p></html>") == nil)
    }

    @Test func anyLockedPartWins() {
        let html = #"{"isAccessibleForFree":true} … {"hasPart":{"isAccessibleForFree":"False","cssSelector":".paywall"}}"#
        #expect(PaywallDetector.isAccessibleForFree(html: html) == false)
    }

    @Test func readsContentTierMeta() {
        #expect(PaywallDetector.isAccessibleForFree(html: #"<meta property="article:content_tier" content="locked">"#) == false)
    }
}
