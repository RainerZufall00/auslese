import Foundation
import Testing
@testable import FeedCore

struct FeedParserTests {
    let feedURL = URL(string: "https://news.example/feed")!

    @Test func parsesRSSWithContentAndDublinCore() throws {
        let feed = try FeedParser.parse(Data(Fixtures.rss.utf8), feedURL: feedURL)
        #expect(feed.title == "Beispiel News")
        #expect(feed.siteURL == URL(string: "https://news.example/"))
        #expect(feed.items.count == 2)

        let first = feed.items[0]
        #expect(first.guid == "id-1")
        #expect(first.title == "Erster Artikel & mehr")
        #expect(first.url == URL(string: "https://news.example/artikel/1"))
        #expect(first.author == "Erika Muster")
        #expect(first.excerpt == "Kurzer Anriss ähnlich")
        #expect(first.contentHTML?.contains("volle Text") == true)
        #expect(first.wordCount == 6) // Skript wird nicht mitgezählt
        #expect(first.imageURL == URL(string: "https://news.example/bild.jpg"))
        #expect(first.publishedAt == ISO8601DateFormatter().date(from: "2026-09-21T06:00:00Z"))

        let second = feed.items[1]
        #expect(second.guid == "https://news.example/artikel/2") // ohne GUID: URL
        #expect(second.imageURL == URL(string: "https://cdn.example/thumb.jpg"))
    }

    @Test func parsesAtom() throws {
        let feed = try FeedParser.parse(Data(Fixtures.atom.utf8), feedURL: feedURL)
        #expect(feed.title == "Beispiel Blog")
        #expect(feed.siteURL == URL(string: "https://blog.example/"))
        let entry = try #require(feed.items.first)
        #expect(entry.guid == "urn:post:1")
        #expect(entry.url == URL(string: "https://blog.example/post"))
        #expect(entry.author == "Max")
        #expect(entry.excerpt == "Zusammenfassung")
        #expect(entry.contentHTML == "<p>Inhalt</p>")
        #expect(entry.publishedAt == ISO8601DateFormatter().date(from: "2026-09-20T10:00:00Z"))
    }

    @Test func parsesJSONFeed() throws {
        let feed = try FeedParser.parse(Data(Fixtures.json.utf8), feedURL: feedURL)
        #expect(feed.title == "JSON Beispiel")
        let item = try #require(feed.items.first)
        #expect(item.guid == "j1")
        #expect(item.title == "JSON-Eintrag")
        #expect(item.imageURL == URL(string: "https://json.example/bild.png"))
        #expect(item.wordCount == 2)
    }

    @Test func plainTextIsNotReadAsHTML() throws {
        let atom = Fixtures.atom
            .replacingOccurrences(of: #"<content type="html">&lt;p&gt;Inhalt&lt;/p&gt;</content>"#, with: #"<content type="text">Nutze List&lt;String&gt; &amp;amp; mehr</content>"#)
            .replacingOccurrences(of: "<summary>Zusammenfassung</summary>", with: "")
        let entry = try #require(try FeedParser.parse(Data(atom.utf8), feedURL: feedURL).items.first)
        #expect(entry.excerpt == "Nutze List<String> &amp; mehr")
        #expect(entry.contentHTML == "<p>Nutze List&lt;String&gt; &amp;amp; mehr</p>")

        let json = Fixtures.json.replacingOccurrences(of: #""content_html": "<p>Hallo Welt</p>""#, with: #""content_text": "Wenn a < b und b > c""#)
        let item = try #require(try FeedParser.parse(Data(json.utf8), feedURL: feedURL).items.first)
        #expect(item.excerpt == "Wenn a < b und b > c")
        #expect(item.wordCount == 8)
    }

    @Test func untitledItemsUseTheirText() throws {
        let feed = try FeedParser.parse(Data(Fixtures.untitled.utf8), feedURL: feedURL)
        #expect(feed.items.first?.title == "Ein Toot ohne Titel")
    }

    @Test func ignoresPlaceholderText() throws {
        let rss = """
        <?xml version="1.0"?>
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>T</title>
        <item><title>Titel</title><link>https://x.example/1</link><description></description>
        <content:encoded><![CDATA[<a href="https://x.example/1"><img src="https://x.example/i.jpg"></a> None]]></content:encoded></item>
        </channel></rss>
        """
        let item = try #require(try FeedParser.parse(Data(rss.utf8), feedURL: feedURL).items.first)
        #expect(item.excerpt == nil)
        #expect(item.wordCount == 0)
        #expect(item.imageURL == URL(string: "https://x.example/i.jpg"))
    }

    @Test func toleratesFourLetterMonths() throws {
        let rss = Fixtures.rss
            .replacingOccurrences(of: "Mon, 21 Sep 2026 08:00:00 +0200", with: "Mon, 21 Sept 2026 08:00:00 +0200")
        let feed = try FeedParser.parse(Data(rss.utf8), feedURL: feedURL)
        #expect(feed.items.first?.publishedAt == ISO8601DateFormatter().date(from: "2026-09-21T06:00:00Z"))
        // Im Text bleibt „Sept“ unangetastet.
        #expect(FeedParser.normalizingDates(Data("<title>Im Sept 2026</title>".utf8)) == Data("<title>Im Sept 2026</title>".utf8))
    }

    @Test func toleratesAuthorsWithAttributes() throws {
        let rss = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel><title>Film</title><link>https://x.example</link>
        <item><title>Neuer Trailer</title><link>https://x.example/1</link>
        <author type="Person" name="Björn Becher" url="https://x.example/autor/23/"/>
        <pubDate>Fri, 25 Sep 2026 08:00:00 +0200</pubDate></item>
        </channel></rss>
        """
        let feed = try FeedParser.parse(Data(rss.utf8), feedURL: feedURL)
        #expect(feed.items.map(\.title) == ["Neuer Trailer"])
    }

    @Test func toleratesWhitespaceBeforeXMLDeclaration() throws {
        let feed = try FeedParser.parse(Data((" \n" + Fixtures.rss).utf8), feedURL: feedURL)
        #expect(feed.items.count == 2)
    }

    @Test func rejectsHTML() {
        #expect(throws: FeedParserError.notAFeed) {
            try FeedParser.parse(Data(Fixtures.html.utf8), feedURL: feedURL)
        }
    }
}

struct HTMLTextTests {
    @Test func feedContentCannotRedirectTheReader() {
        #expect(HTMLText.withoutRedirects("<p>Text</p><META http-equiv=refresh content='0;url=https://boese.example'>")
            == "<p>Text</p><x-META http-equiv=refresh content='0;url=https://boese.example'>")
        // Auch verschachtelt oder mit ungewöhnlichem Trennzeichen bleibt kein gültiges Tag übrig.
        for html in ["<me<metata http-equiv=refresh>", "<meta/http-equiv=refresh>", "<meta \u{0308} http-equiv=refresh>", "<base href=/>"] {
            let result = HTMLText.withoutRedirects(html).lowercased()
            #expect(!result.contains("<meta") && !result.contains("<base"), "\(html)")
        }
        #expect(HTMLText.withoutRedirects("<p>Metal &lt;meta&gt; bleibt</p>") == "<p>Metal &lt;meta&gt; bleibt</p>")
    }

    @Test func splitsHTMLIntoParagraphs() {
        let html = "<h2>Überblick</h2><p>Erster <b>Absatz</b>.</p><p>Zweiter&nbsp;Absatz.<br>Neue Zeile</p><p> </p>"
        #expect(HTMLText.paragraphs(from: html) == ["Überblick", "Erster Absatz.", "Zweiter Absatz.", "Neue Zeile"])
    }

    @Test func stripsTagsAndDecodesEntities() {
        let html = "<p>Caf&eacute; &amp; K&#252;che&#x21;</p><style>p{}</style><br/>Ende&nbsp;hier"
        #expect(HTMLText.plainText(from: html) == "Café & Küche! Ende hier")
    }

    @Test func leavesUnknownEntitiesAlone() {
        #expect(HTMLText.decodeEntities("&foo; &amp;") == "&foo; &")
    }

    @Test func truncatesAtWordBoundary() {
        #expect(HTMLText.truncate("Eins zwei drei vier", to: 10) == "Eins zwei…")
        #expect(HTMLText.truncate("kurz", to: 10) == "kurz")
    }
}
