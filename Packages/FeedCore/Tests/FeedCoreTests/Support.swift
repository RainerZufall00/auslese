import Foundation
import Synchronization
@testable import FeedCore

/// HTTP-Attrappe: liefert vorbereitete Antworten und merkt sich alle Anfragen.
final class MockHTTPClient: HTTPClient {
    struct Stub: Sendable {
        var status: Int = 200
        var body: String
        var headers: [String: String] = [:]
        /// Wird geliefert, wenn die Anfrage passende Conditional-GET-Header trägt.
        var etag: String?
    }

    private let stubs: Mutex<[URL: Stub]>
    private let failures = Mutex<[URL: URLError.Code]>([:])
    private let log = Mutex<[URLRequest]>([])

    init(_ stubs: [String: Stub] = [:]) {
        self.stubs = Mutex(Dictionary(uniqueKeysWithValues: stubs.map { (URL(string: $0.key)!, $0.value) }))
    }

    var requests: [URLRequest] { log.withLock { $0 } }

    func stub(_ url: String, _ stub: Stub) {
        stubs.withLock { $0[URL(string: url)!] = stub }
    }

    func fail(_ url: String, with code: URLError.Code) {
        failures.withLock { $0[URL(string: url)!] = code }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        log.withLock { $0.append(request) }
        let url = request.url!
        if let code = failures.withLock({ $0[url] }) { throw URLError(code) }
        guard let stub = stubs.withLock({ $0[url] }) else {
            return HTTPResponse(data: Data(), statusCode: 404, url: url)
        }
        if let etag = stub.etag, request.value(forHTTPHeaderField: "If-None-Match") == etag {
            return HTTPResponse(data: Data(), statusCode: 304, url: url)
        }
        var headers = stub.headers
        if let etag = stub.etag { headers["ETag"] = etag }
        return HTTPResponse(data: Data(stub.body.utf8), statusCode: stub.status, url: url, headers: headers)
    }
}

enum Fixtures {
    static let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:media="http://search.yahoo.com/mrss/">
      <channel>
        <title>Beispiel News</title>
        <link>https://news.example/</link>
        <item>
          <title>Erster Artikel &amp; mehr</title>
          <link>/artikel/1</link>
          <guid isPermaLink="false">id-1</guid>
          <pubDate>Mon, 21 Sep 2026 08:00:00 +0200</pubDate>
          <dc:creator>Erika Muster</dc:creator>
          <description>&lt;p&gt;Kurzer &lt;b&gt;Anriss&lt;/b&gt; &amp;auml;hnlich&lt;/p&gt;</description>
          <content:encoded><![CDATA[<p>Der volle Text mit <img src="/bild.jpg"> vier Wörtern.</p><script>alert(1)</script>]]></content:encoded>
        </item>
        <item>
          <title>Zweiter Artikel</title>
          <link>https://news.example/artikel/2</link>
          <pubDate>Mon, 21 Sep 2026 09:00:00 +0200</pubDate>
          <description>Nur Text</description>
          <media:thumbnail url="https://cdn.example/thumb.jpg"/>
        </item>
      </channel>
    </rss>
    """

    static let atom = """
    <?xml version="1.0" encoding="utf-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Beispiel Blog</title>
      <link href="https://blog.example/feed.atom" rel="self"/>
      <link href="https://blog.example/"/>
      <id>urn:blog</id>
      <updated>2026-09-21T10:00:00Z</updated>
      <entry>
        <title>Atom-Eintrag</title>
        <link rel="alternate" href="https://blog.example/post"/>
        <id>urn:post:1</id>
        <published>2026-09-20T10:00:00Z</published>
        <updated>2026-09-21T10:00:00Z</updated>
        <author><name>Max</name></author>
        <summary>Zusammenfassung</summary>
        <content type="html">&lt;p&gt;Inhalt&lt;/p&gt;</content>
      </entry>
    </feed>
    """

    static let json = """
    {
      "version": "https://jsonfeed.org/version/1.1",
      "title": "JSON Beispiel",
      "home_page_url": "https://json.example/",
      "items": [
        { "id": "j1", "url": "https://json.example/1", "title": "JSON-Eintrag",
          "content_html": "<p>Hallo Welt</p>", "date_published": "2026-09-21T10:00:00Z",
          "image": "https://json.example/bild.png" }
      ]
    }
    """

    /// Mastodon-Feeds haben keine Titel.
    static let untitled = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>Mastodon</title>
        <link>https://social.example/@user</link>
        <item>
          <guid>https://social.example/@user/1</guid>
          <link>https://social.example/@user/1</link>
          <pubDate>Mon, 21 Sep 2026 08:00:00 +0000</pubDate>
          <description>&lt;p&gt;Ein Toot ohne Titel&lt;/p&gt;</description>
        </item>
      </channel>
    </rss>
    """

    static let html = """
    <!doctype html>
    <html><head>
      <title>Seite</title>
      <link rel="stylesheet" href="/style.css">
      <link rel="alternate" type="application/rss+xml" title="Beiträge" href="/feed/">
      <link rel="alternate" type="application/rss+xml" title="Kommentare" href="/comments/feed/">
      <link type='application/atom+xml' href='https://site.example/atom.xml' rel='alternate'>
    </head><body></body></html>
    """
}
