import Foundation
import JavaScriptCore
import SwiftSoup

/// Was der Lesemodus aus der Originalseite gewonnen hat.
public struct ExtractedArticle: Sendable, Hashable {
    /// Bereinigtes HTML des Artikelinhalts – `nil`, wenn die Seite nicht lesbar war (Video, Paywall-Anriss, Übersicht).
    public var contentHTML: String?
    public var wordCount: Int
    /// `false` = Bezahlartikel, `true` = frei, `nil` = unbekannt (siehe `PaywallDetector`).
    public var isAccessibleForFree: Bool?
    /// Kein Volltext, weil auch die Seite nur diese paar Sätze hat (Kurzmeldung) – der Feed-Text ist schon alles.
    public var isShortItem = false
}

public enum ArticleExtractionError: Error, Equatable {
    case httpStatus(Int)
    /// Die Seite leitet auf eine Cookie-Einwilligung um. Die App stimmt nie selbst zu.
    case consentRequired
    case scriptUnavailable

    /// Der Server ist nur gerade überlastet oder gestört (HTTP 429 und 5xx) – später klappt es wahrscheinlich.
    public var isTemporary: Bool {
        if case .httpStatus(let status) = self { status == 429 || status >= 500 } else { false }
    }
}

/// Cookies, die der Nutzer selbst gesetzt hat (Zustimmung oder Login im Browser der App) – nur für Websites, die er dafür
/// freigegeben hat. Sonst schickt der Lesemodus nie Cookies.
public protocol ReaderCookieProvider: Sendable {
    /// Der `Cookie`-Header für diese Seite, oder `nil`.
    func cookieHeader(for url: URL) async -> String?
}

/// Lesemodus: holt die Artikelseite (ohne Cookies – außer für freigegebene Websites, ohne JavaScript der Seite) und extrahiert den Text
/// mit Mozillas Readability – derselben Bibliothek wie der Lesemodus in Firefox.
///
/// Readability braucht ein DOM. Statt einer WebView (die Skripte und Tracker der Seite ausführen würde)
/// normalisiert SwiftSoup das HTML, und `JSDOMParser` baut daraus ein DOM in JavaScriptCore.
/// Die Skripte werden erst beim ersten Bedarf geladen.
public struct ArticleExtractor: Sendable {
    static let minimumWordCount = 40
    /// Metered-Paywalls (z. B. The Verge) liefern trotzdem den vollen Text; darunter ist es nur der Anriss.
    static let minimumPaywalledWordCount = 250
    /// Die Paywall-Angabe steht im Seitenkopf: SPIEGEL nach 4 KB, WELT und NZZ nach 30 KB, FAZ nach 160 KB.
    static let paywallCheckLimit = 200_000

    private let http: any HTTPClient
    private let cookies: (any ReaderCookieProvider)?

    public init(http: any HTTPClient = URLSessionHTTPClient(), cookies: (any ReaderCookieProvider)? = nil) {
        self.http = http
        self.cookies = cookies
    }

    /// - Parameter feedText: Titel und Anriss aus dem Feed. Der extrahierte Text muss dazu passen –
    ///   sonst war es die falsche Seite (Übersicht, Einwilligung, Fehlerseite) und der Feed-Text bleibt.
    public func extract(from url: URL, feedText: String? = nil) async throws -> ExtractedArticle {
        let response = try await http.send(await pageRequest(for: url))
        guard (200..<300).contains(response.statusCode) else {
            throw ArticleExtractionError.httpStatus(response.statusCode)
        }
        if Self.isConsentPage(response.url, requested: url) {
            throw ArticleExtractionError.consentRequired
        }
        let html = Self.decode(response.data, contentType: response.header("Content-Type"))
        return try Self.extract(html: html, url: response.url, feedText: feedText)
    }

    /// Fragt nur nach der Bezahlschranke, ohne die ganze Seite zu laden und zu lesen.
    /// - Returns: `false` = Bezahlartikel, `true` = frei, `nil` = die Seite sagt nichts oder lässt uns nicht hinein.
    /// - Throws: Nur, wenn das Netz scheitert – dann lohnt ein zweiter Versuch.
    public func isAccessibleForFree(_ url: URL) async throws -> Bool? {
        let response = try await http.sendPrefix(await pageRequest(for: url), limit: Self.paywallCheckLimit, isEnough: PaywallDetector.hasMarker)
        guard (200..<300).contains(response.statusCode), !Self.isConsentPage(response.url, requested: url) else { return nil }
        return PaywallDetector.isAccessibleForFree(html: Self.decode(response.data, contentType: response.header("Content-Type")))
    }

    private func pageRequest(for url: URL) async -> URLRequest {
        var request = URLRequest(url: url)
        if let cookie = await cookies?.cookieHeader(for: url) {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        // Manche Verlage (z. B. ZEIT) sperren unbekannte Clients aus; die App bleibt über den Zusatz erkennbar.
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1 Auslese/1.0"

    /// Umleitung auf eine Einwilligungsseite (Golem: `/sonstiges/zustimmung/`, Google: `consent.…`).
    public static func isConsentPage(_ final: URL, requested: URL) -> Bool {
        guard final.path() != requested.path() || final.host() != requested.host() else { return false }
        let host = final.host()?.lowercased() ?? ""
        // Nur ganze Pfadteile zählen: „/netzpolitik/cookie-banner-urteil.html“ ist ein Artikel.
        let parts = final.path().lowercased().split(separator: "/").map { $0.split(separator: ".").first ?? $0 }
        return host.hasPrefix("consent.") || parts.contains { $0.hasPrefix("cmp") || consentPathParts.contains($0) }
    }

    private static let consentPathParts: Set<Substring> = [
        "zustimmung", "einwilligung", "consent", "privacy-gate", "cookie", "cookies", "cookie-consent", "cookieconsent", "cookie-wall", "cookiewall",
    ]

    /// Reine Extraktion aus vorhandenem HTML (für Tests und bereits geladene Seiten).
    public static func extract(html: String, url: URL, feedText: String? = nil) throws -> ExtractedArticle {
        // Die Paywall-Auskunft zählt auch dann, wenn die Seite selbst nicht lesbar ist.
        let accessible = PaywallDetector.isAccessibleForFree(html: html)
        let normalized = try normalize(html, url: url)
        guard let content = try Readability.parse(html: normalized, url: url) else {
            return ExtractedArticle(contentHTML: nil, wordCount: 0, isAccessibleForFree: accessible)
        }
        // Ohne erkennbaren Artikel liefert Readability den ganzen Seiteninhalt – das ist kein Lesemodus.
        let text = HTMLText.plainText(from: content)
        let wordCount = HTMLText.wordCount(of: text)
        // Hinter einer harten Paywall bleibt nur der Anriss (oft mit Druck- oder Abo-Hinweisen) – der Feed-Text ist besser.
        let isTeaserBehindPaywall = accessible == false && wordCount < minimumPaywalledWordCount
        if wordCount < minimumWordCount, wordCount > 0, accessible != false, matchesFeedText(text, feedText: feedText) {
            var short = ExtractedArticle(contentHTML: nil, wordCount: 0, isAccessibleForFree: accessible)
            short.isShortItem = true
            return short
        }
        guard wordCount >= minimumWordCount,
              !isTeaserBehindPaywall,
              try linkDensity(of: content) <= maximumLinkDensity,
              matchesFeedText(text, feedText: feedText)
        else {
            return ExtractedArticle(contentHTML: nil, wordCount: 0, isAccessibleForFree: accessible)
        }
        return ExtractedArticle(contentHTML: content, wordCount: wordCount, isAccessibleForFree: accessible)
    }

    /// Mehr als die Hälfte Link-Text: eher Navigation oder Linkliste als ein Artikel.
    static let maximumLinkDensity = 0.5

    static func linkDensity(of html: String) throws -> Double {
        let document = try SwiftSoup.parseBodyFragment(html)
        let total = HTMLText.wordCount(of: try document.text())
        guard total > 0 else { return 1 }
        let linked = HTMLText.wordCount(of: try document.select("a").text())
        return Double(linked) / Double(total)
    }

    /// Mindestens ein Drittel der markanten Wörter aus Titel und Anriss muss im Volltext vorkommen.
    static func matchesFeedText(_ text: String, feedText: String?) -> Bool {
        guard let feedText else { return true }
        let expected = significantWords(feedText)
        guard expected.count >= 4 else { return true }
        let found = significantWords(text)
        return Double(expected.intersection(found).count) / Double(expected.count) >= 1.0 / 3
    }

    private static func significantWords(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { $0.count >= 6 }.map(String.init))
    }

    /// Echtes HTML ist selten wohlgeformt; `JSDOMParser` erwartet aber sauberes Markup.
    /// SwiftSoup parst nach HTML5-Regeln und schreibt es in XML-Syntax zurück – dort haben alle Attribute
    /// einen Wert (`data-x=""`), woran `JSDOMParser` sonst scheitert. Skripte und Styles fliegen dabei raus;
    /// Readability bräuchte sie ohnehin nicht.
    static func normalize(_ html: String, url: URL) throws -> String {
        let document = try SwiftSoup.parse(html, url.absoluteString)
        // Seitengerüst entfernen: Readability wertet es zwar ab, fällt aber bei dünnen Seiten darauf zurück.
        try document.select("script, style, noscript, template, iframe, svg, link, nav, footer, aside, form, button, [role=navigation]").remove()
        // Relative Links und Bilder absolut machen; `JSDOMParser` kennt die Basis-URL nicht zuverlässig.
        for (selector, attribute) in [("a[href]", "href"), ("img[src]", "src")] {
            for element in try document.select(selector) {
                let absolute = try element.absUrl(attribute)
                if !absolute.isEmpty { try element.attr(attribute, absolute) }
            }
        }
        document.outputSettings().prettyPrint(pretty: false).syntax(syntax: .xml)
        return try document.outerHtml()
    }

    static func decode(_ data: Data, contentType: String?) -> String {
        if let charset = contentType?.lowercased().firstMatch(of: /charset="?([a-z0-9_\-]+)/)?.1 {
            let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(String(charset) as CFString))
            if encoding != UInt(kCFStringEncodingInvalidId), let text = String(data: data, encoding: String.Encoding(rawValue: encoding)) {
                return text
            }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }
}

/// Dünne Hülle um Readability.js in JavaScriptCore.
enum Readability {
    /// Die Skripte liegen im Paket und werden nur einmal gelesen – und erst, wenn sie gebraucht werden.
    private static let scripts: [String]? = {
        guard let directory = Bundle.module.url(forResource: "Readability", withExtension: nil) else { return nil }
        return try? ["JSDOMParser.js", "Readability.js"].map {
            try String(contentsOf: directory.appending(path: $0), encoding: .utf8)
        }
    }()

    /// - Returns: Den Artikelinhalt als HTML oder `nil`, wenn die Seite nicht lesbar ist.
    static func parse(html: String, url: URL) throws -> String? {
        guard let scripts, let context = JSContext() else { throw ArticleExtractionError.scriptUnavailable }
        var scriptError: String?
        context.exceptionHandler = { _, exception in scriptError = exception?.toString() }
        for script in scripts { context.evaluateScript(script) }
        guard scriptError == nil else { throw ArticleExtractionError.scriptUnavailable }

        context.setObject(html, forKeyedSubscript: "pageHTML" as NSString)
        context.setObject(url.absoluteString, forKeyedSubscript: "pageURL" as NSString)
        let result = context.evaluateScript("""
            (function () {
              var doc = new JSDOMParser().parse(pageHTML, pageURL);
              if (!doc || !doc.documentElement) { return null; }
              var article = new Readability(doc, { charThreshold: 300 }).parse();
              return article && article.content ? article.content : null;
            })()
            """)
        guard let result, result.isString else { return nil }
        return result.toString()
    }
}
