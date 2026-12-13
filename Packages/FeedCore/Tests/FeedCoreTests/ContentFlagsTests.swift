import Foundation
import Testing
@testable import FeedCore

struct ContentFlagsTests {
    /// Titel und Kategorien aus echten Feeds.
    @Test(arguments: [
        ("Anzeige: Microsoft 365 Security für sichere Arbeitsumgebungen", [String](), nil as String?),
        ("[Sponsor] Mux: Turn Your Video Into Context", [], nil),
        ("heise-Angebot: iX-Workshop: Spurensicherung nach M365-Angriff", [], nil),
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

    /// Echte Beispiele: ZDFheute-Ticker, tagesschau-Sendungen, ZDF-Videoübersicht.
    @Test(arguments: [
        ("Schlagzeilen", "https://www.zdfheute.de/newsticker/schlagzeilen-100.html", 9),
        ("tagesthemen", "https://www.tagesschau.de/tagesthemen/tt-12884.html", 3),
        ("tagesschau in 100 Sekunden", "https://www.tagesschau.de/tagesschau_in_100_sekunden/video-1656722.html", 6),
        ("Aktuelle Sendungs-Videos", "https://www.zdfheute.de/thema/video-150.html", 17),
        ("Aktuelle Pressemitteilungen des ZDF", "https://presseportal.zdf.de/pressemitteilungen/", 4),
    ])
    func detectsNonArticles(title: String, url: String, words: Int) {
        #expect(ContentFlags.detect(title: title, url: URL(string: url), wordCount: words).isNonArticle)
    }

    @Test func keepsShortNewsAndLongTexts() {
        // Normale Meldung mit kurzem Teaser bleibt ein Artikel …
        #expect(!ContentFlags.detect(title: "Spahn verzichtet auf Sitz im Haushaltsausschuss",
                                     url: URL(string: "https://www.tagesschau.de/inland/spahn-100.html"), wordCount: 12).isNonArticle)
        // … ebenso ein Video mit ausführlichem Text – und ohne Wortzahl wird gar nicht geprüft.
        #expect(!ContentFlags.detect(title: "Klimawandel", url: URL(string: "https://x.example/video-1"), wordCount: 250).isNonArticle)
        #expect(!ContentFlags.detect(title: "Schlagzeilen").isNonArticle)
        // Reine Überschriften sind bei ZEIT und ORF normal; Blog-Slugs direkt unter der Domain auch.
        #expect(!ContentFlags.detect(title: "Biontech schließt mehrere Standorte", url: URL(string: "https://orf.at/stories/3443496/"), wordCount: 0).isNonArticle)
        #expect(!ContentFlags.detect(title: "Warum ich Nextcloud verlasse", url: URL(string: "https://blog.example/warum-ich-nextcloud-verlasse/"), wordCount: 20).isNonArticle)
    }

    @Test func parserSetsFlags() throws {
        let rss = """
        <?xml version="1.0"?>
        <rss version="2.0"><channel><title>T</title>
        <item><title>Anzeige: Günstiger Fernseher</title><link>https://x.example/1</link></item>
        <item><title>heise+ | Großer Test</title><link>https://x.example/2</link></item>
        <item><title>Normale Meldung aus Berlin</title><link>https://x.example/3</link><category>Politik</category></item>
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

struct PaywallSamplingTests {
    @Test func sourcesWithPaywallsAreCheckedCompletely() {
        #expect(PaywallSampling.checks(checked: 40, locked: 1, pending: 30) == 30)
    }

    @Test func otherSourcesAreSampledUntilTheyCountAsFree() {
        #expect(PaywallSampling.checks(checked: 0, locked: 0, pending: 30) == 3)
        #expect(PaywallSampling.checks(checked: 0, locked: 0, pending: 1) == 1)
        #expect(PaywallSampling.checks(checked: 10, locked: 0, pending: 30) == 2)
        #expect(PaywallSampling.checks(checked: 12, locked: 0, pending: 30) == 0)
    }
}

struct LocalNewsTests {
    @Test func worldSportAndEntertainmentAreNotLocal() {
        // Free Malaysia Today, New Straits Times, Utusan Malaysia, Bangkok Post (Messung 13.12.2026).
        #expect(ContentFlags.detect(title: "Man City’s appeal against charges to begin on Monday", categories: ["Top Sports", "Sports"]).isNotLocalNews)
        #expect(ContentFlags.detect(title: "Survivors in shock", url: URL(string: "https://www.nst.com.my/world/world/2026/12/1")).isNotLocalNews)
        #expect(ContentFlags.detect(title: "Harimau terlepas", categories: ["Luar Negara"]).isNotLocalNews)
        #expect(ContentFlags.detect(title: "BTS concert", categories: ["Entertainment"]).isNotLocalNews)
        #expect(ContentFlags.detect(title: "Putin says", url: URL(string: "https://www.bangkokpost.com/world/3155"))
            .isNotLocalNews)
    }

    @Test func localNewsStays() {
        #expect(!ContentFlags.detect(title: "Abang Johari to unveil new cabinet", categories: ["Nation", "Sarawak News"]).isNotLocalNews)
        #expect(!ContentFlags.detect(title: "Crocodile sighting", url: URL(string: "https://www.malaymail.com/news/malaysia/2026/12/13/x")).isNotLocalNews)
        // Erst ab der vierten Ebene steht der Titel – „world“ darin zählt nicht.
        #expect(!ContentFlags.detect(title: "x", url: URL(string: "https://example.com/news/2026/12/world-heritage-site")).isNotLocalNews)
    }
}

struct PaywallMarkerTests {
    @Test func theCheckStopsOnlyOnceTheValueHasArrived() {
        let head = Data(#"<script>{"isAccessibleForFree":false,"#.utf8)
        #expect(!PaywallDetector.hasMarker(Data("<html><head>".utf8)))
        #expect(!PaywallDetector.hasMarker(head))
        #expect(PaywallDetector.hasMarker(head + Data(repeating: 32, count: 512)))
    }
}

struct PlaceMatcherTests {
    let malaysia = PlaceMatcher(terms: ["malaysia*", "malaysisch*", "kuala lumpur", "sabah"])!

    @Test func findsTheCountryInTitleAndFirstSentence() {
        #expect(malaysia.matches(title: "Waldbrände in Malaysias Norden", excerpt: nil))
        #expect(malaysia.matches(title: "Hunderte fliehen vor den Flammen", excerpt: "In Sabah brennen seit Tagen Wälder. Die Regierung …"))
        #expect(malaysia.matches(title: "Malaysia-Reise: Was Urlauber wissen müssen", excerpt: nil))
        #expect(malaysia.matches(title: "Proteste in Kuala Lumpur", excerpt: nil))
    }

    @Test func ignoresOtherWordsAndLaterMentions() {
        // „sabah“ nur als ganzes Wort; spätere Sätze erwähnen Länder oft nur nebenbei.
        #expect(!malaysia.matches(title: "Sabahattin Ali zum Gedenken", excerpt: nil))
        #expect(!malaysia.matches(title: "Trump reist nach Asien", excerpt: "Der Präsident besucht vier Länder. Stationen sind Japan und Malaysia."))
    }
}
