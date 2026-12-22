import Foundation
import Testing
@testable import FeedCore

struct ArticleExtractorTests {
    static let page = """
    <!DOCTYPE html>
    <html
      lang="de"
      data-responsive
        data-consentmanagement
    >
    <head>
      <title>Testartikel</title>
      <script>trackEverything()</script>
    </head>
    <body>
      <nav><a href="/">Start</a><a href="/news">News</a></nav>
      <article>
        <h1>Große Überschrift</h1>
        <p>Erster Absatz mit genug Text, damit Readability ihn als Inhalt erkennt. Er erzählt von einem Ereignis,
        das viele Menschen bewegt, und liefert Hintergründe, Zitate und Einordnung in ausreichender Länge.
        <p>Zweiter Absatz ohne schließendes Tag, wie es auf echten Seiten oft vorkommt. Auch er enthält viele Wörter,
        damit die Mindestlänge sicher erreicht wird und der Test stabil bleibt, egal wie Readability gewichtet.
        <p>Dritter Absatz mit einem <a href="/weiter">relativen Link</a> und einem Bild <img src="/bild.jpg">,
        die beide auf absolute Adressen umgeschrieben werden sollten, damit der Reader sie anzeigen kann.
      </article>
      <footer>Impressum · Datenschutz · Cookies</footer>
    </body>
    </html>
    """

    @Test func extractsArticleFromMessyHTML() throws {
        let result = try ArticleExtractor.extract(html: Self.page, url: URL(string: "https://news.example/artikel/1")!)
        let content = try #require(result.contentHTML)
        #expect(content.contains("Zweiter Absatz"))
        #expect(!content.contains("Impressum"))
        #expect(!content.contains("trackEverything"))
        #expect(content.contains("https://news.example/bild.jpg"))
        #expect(result.wordCount > 60)
        #expect(result.isAccessibleForFree == nil)
    }

    @Test func checksPaywallsWithoutReadingThePage() async throws {
        let locked = "https://news.example/plus", free = "https://news.example/frei", silent = "https://news.example/still"
        let http = MockHTTPClient([
            locked: .init(body: #"<script>{"isAccessibleForFree":false}</script>"#),
            free: .init(body: #"<script>{"isAccessibleForFree":true}</script>"#),
            silent: .init(body: "<html></html>"),
        ])
        let extractor = ArticleExtractor(http: http)
        #expect(try await extractor.isAccessibleForFree(URL(string: locked)!) == false)
        #expect(try await extractor.isAccessibleForFree(URL(string: free)!) == true)
        #expect(try await extractor.isAccessibleForFree(URL(string: silent)!) == nil)
        // Gesperrte Seiten sind keine Netzfehler: `nil`, damit es nicht bei jedem Abruf neu versucht wird.
        #expect(try await extractor.isAccessibleForFree(URL(string: "https://news.example/404")!) == nil)
    }

    @Test func paywallTeasersAreDiscardedButReported() throws {
        let paywalled = Self.page.replacingOccurrences(of: "<script>trackEverything()</script>", with: #"<script type="application/ld+json">{"isAccessibleForFree":false}</script>"#)
        let result = try ArticleExtractor.extract(html: paywalled, url: URL(string: "https://news.example/artikel/1")!)
        #expect(result.contentHTML == nil)
        #expect(result.isAccessibleForFree == false)
    }

    @Test func rejectsNavigationOnlyPages() throws {
        let links = (1...30).map { "<li><a href=\"/rubrik/\($0)\">Rubrik Nummer \($0) mit Unterpunkten</a></li>" }.joined()
        let html = "<html><body><div><ul>\(links)</ul><p>© Sender</p></div></body></html>"
        #expect(try ArticleExtractor.extract(html: html, url: URL(string: "https://x.example/podcast")!).contentHTML == nil)
    }

    @Test func rejectsTextUnrelatedToTheFeed() throws {
        let url = URL(string: "https://news.example/artikel/1")!
        let unrelated = try ArticleExtractor.extract(html: Self.page, url: url, feedText: "Künstliche Intelligenz hackt unkontrolliert Websites und Forscher warnen")
        #expect(unrelated.contentHTML == nil)
        #expect(unrelated.isAccessibleForFree == nil)
        let matching = try ArticleExtractor.extract(html: Self.page, url: url, feedText: "Große Überschrift: Ereignis bewegt viele Menschen mit Hintergründen und Einordnung")
        #expect(matching.wordCount > 60)
    }

    @Test func rejectsPagesWithoutArticle() throws {
        #expect(try ArticleExtractor.extract(html: "<html><body><p>Kurz.</p></body></html>", url: URL(string: "https://x.example")!).contentHTML == nil)
    }

    @Test func fetchesViaHTTPClient() async throws {
        let http = MockHTTPClient(["https://news.example/artikel/1": .init(body: Self.page)])
        let result = try await ArticleExtractor(http: http).extract(from: URL(string: "https://news.example/artikel/1")!)
        #expect(result.contentHTML?.contains("Erster Absatz") == true)
        await #expect(throws: ArticleExtractionError.httpStatus(404)) {
            try await ArticleExtractor(http: http).extract(from: URL(string: "https://news.example/fehlt")!)
        }
    }

    @Test func onlyOverloadedServersAreWorthAnotherTry() {
        for status in [429, 500, 503] { #expect(ArticleExtractionError.httpStatus(status).isTemporary) }
        for status in [401, 403, 404, 410, 451] { #expect(!ArticleExtractionError.httpStatus(status).isTemporary) }
        #expect(!ArticleExtractionError.consentRequired.isTemporary)
    }

    @Test func recognizesConsentRedirects() {
        let article = URL(string: "https://www.golem.de/news/f-droid-2609-213418.html")!
        #expect(ArticleExtractor.isConsentPage(URL(string: "https://www.golem.de/sonstiges/zustimmung/auswahl.html?from=x")!, requested: article))
        #expect(ArticleExtractor.isConsentPage(URL(string: "https://consent.youtube.com/ml?continue=x")!, requested: article))
        #expect(ArticleExtractor.isConsentPage(URL(string: "https://news.example/cookie-consent.html")!, requested: article))
        #expect(ArticleExtractor.isConsentPage(URL(string: "https://news.example/privacy-gate/accept")!, requested: article))
        // Ein Artikel über Cookies ist keine Einwilligungsseite – auch nicht nach einer gewöhnlichen Weiterleitung.
        #expect(!ArticleExtractor.isConsentPage(URL(string: "https://news.example/netzpolitik/cookie-banner-urteil-1234.html")!, requested: article))
        #expect(!ArticleExtractor.isConsentPage(URL(string: "https://news.example/politik/zustimmung-zur-regierung-sinkt")!, requested: article))
        #expect(!ArticleExtractor.isConsentPage(article, requested: article))
        #expect(!ArticleExtractor.isConsentPage(URL(string: "https://www.golem.de/news/f-droid-neu.html")!, requested: article))
    }

    @Test func decodesDeclaredCharset() {
        let latin1 = "Grüße".data(using: .isoLatin1)!
        #expect(ArticleExtractor.decode(latin1, contentType: "text/html; charset=ISO-8859-1") == "Grüße")
        #expect(ArticleExtractor.decode(Data("Grüße".utf8), contentType: nil) == "Grüße")
    }
}
