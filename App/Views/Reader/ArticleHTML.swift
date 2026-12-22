import FeedCore
import Foundation
import Storage

/// Rendert einen Artikel als ruhige, lesbare HTML-Seite mit Systemschrift und Dark Mode.
enum ArticleHTML {
    /// „Kurz gesagt“ oben im Artikel.
    enum Summary: Equatable {
        case none
        /// Wird gerade erzeugt – mit dem bisherigen Text oder, solange noch keiner da ist, einer Ladeanimation.
        case pending(String?)
        case text(String)
        /// Hat nicht geklappt – mit kurzem Grund und, wenn ein neuer Versuch lohnt, einem Knopf dafür.
        /// `action`: wohin der Knopf führt – `nil` = neuer Versuch (`summarizeURL`).
        case failed(message: String, button: String?, action: URL? = nil)
    }

    /// Der Knopf in „Kurz gesagt“ öffnet diese Adresse; der Reader fängt sie ab und startet einen neuen Versuch.
    static let summarizeURL = URL(string: "auslese-reader://summarize")!
    /// „Im Browser zustimmen“ unter dem Hinweis zur Cookie-Abfrage.
    static let consentURL = URL(string: "auslese-reader://consent")!
    /// „Quelle entfolgen“, wenn sie zu wenig Text für „Kurz gesagt“ liefert.
    static let unfollowURL = URL(string: "auslese-reader://unfollow")!

    static func render(_ article: Article, source: Source, siblings: [ArticleItem] = [], summary: Summary = .none, design: AppDesign = .calm) -> String {
        let date = article.publishedAt.formatted(date: .long, time: .shortened)
        let byline = [article.author, date].compactMap { $0 }.map(escape).joined(separator: " · ")
        let body = article.readableContent.map(HTMLText.withoutRedirects) ?? article.excerpt.map { "<p>\(escape($0))</p>" } ?? ""
        let hint: String? = if article.isLocked(in: source) {
            String(localized: "Dieser Artikel liegt hinter einer Bezahlschranke. Mit einem Abo liest du ihn vollständig über „Original öffnen“.")
        } else if article.fullContent == nil && article.wordCount < 80 && article.url != nil {
            if article.fullTextFetchedAt == nil {
                String(localized: "Der Feed liefert nur einen Anriss – der vollständige Text wird geladen …")
            } else {
                fullTextHint(article.fullTextFailure, source: source)
            }
        } else {
            nil
        }
        let consentButton = hint != nil && article.fullContent == nil && article.fullTextFailure == .consent
            ? "<a class=\"summary-retry\" href=\"\(consentURL.absoluteString)\">\(escape(String(localized: "Im Browser zustimmen")))</a>"
            : ""
        let fallback = hint.map { "<p class=\"hint\">\(escape($0))</p>\(consentButton)" } ?? ""
        let related = siblings.isEmpty ? "" : """
            <section class="related">
              <h2>\(escape(String(localized: "Auch berichtet von")))</h2>
              <ul>\(siblings.map(relatedItem).joined())</ul>
            </section>
            """
        return document(source: source.title, title: article.title, byline: byline, content: """
            \(summaryBlock(summary))
            <article>\(body)</article>
            \(fallback)
            \(related)
            """, design: design)
    }

    /// Eine Webseite aus dem Browser der App im Lesemodus. `contentHTML` kommt aus dem `ArticleExtractor`.
    static func render(webPage url: URL, title: String, contentHTML: String, design: AppDesign) -> String {
        document(source: url.host() ?? "", title: title, byline: "",
                 content: "<article>\(HTMLText.withoutRedirects(contentHTML))</article>", design: design)
    }

    /// Das gemeinsame Gerüst. `content` ist fertiges HTML, alles andere reiner Text (`byline` schon maskiert).
    private static func document(source: String, title: String, byline: String, content: String, design: AppDesign) -> String {
        """
        <!doctype html>
        <html lang="\(Bundle.main.preferredLocalizations.first ?? "de")">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, minimum-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data:; media-src https:; style-src 'unsafe-inline'; frame-src https:; form-action 'none'; base-uri 'none'">
        <style>\(css)\(design == .vivid ? vividCSS : "")</style>
        </head>
        <body>
        <header>
          <p class="source">\(escape(source))</p>
          <h1>\(escape(title))</h1>
          <p class="byline">\(byline)</p>
        </header>
        \(content)
        </body>
        </html>
        """
    }

    /// Warum der Lesemodus keinen Volltext hat – so genau, wie es der Abruf weiß.
    static func fullTextHint(_ failure: FullTextFailure?, source: Source) -> String {
        switch failure {
        case .consent:
            String(localized: "\(source.title) verlangt vor dem Lesen eine Cookie-Zustimmung. Stimme einmal selbst im Browser zu – danach nutzt der Lesemodus deine Auswahl für diese Website.")
        case .blocked:
            String(localized: "\(source.title) lässt den Lesemodus nicht zu. Den vollständigen Artikel öffnest du über „Original öffnen“.")
        case .short:
            String(localized: "Eine Kurzmeldung – mehr Text steht auch auf der Website nicht.")
        case .unreadable:
            String(localized: "Auf der Seite ließ sich kein Artikeltext finden – etwa bei Videos, Live-Tickern oder Bildergalerien. Den vollständigen Beitrag öffnest du über „Original öffnen“.")
        case .offline:
            String(localized: "Der vollständige Text ließ sich gerade nicht laden. Beim nächsten Öffnen versucht es der Lesemodus noch einmal.")
        case nil:
            String(localized: "Der Feed liefert nur einen Anriss, und die Website lässt den Lesemodus nicht zu (sie blockiert ihn oder verlangt erst eine Cookie-Zustimmung). Den vollständigen Artikel öffnest du über „Original öffnen“.")
        }
    }

    static func summaryBlock(_ summary: Summary) -> String {
        let text: String
        let isPending: Bool
        switch summary {
        case .none: return ""
        case .failed(let message, let button, let target):
            let action = button.map { "<a class=\"summary-retry\" href=\"\((target ?? summarizeURL).absoluteString)\">\(escape($0))</a>" } ?? ""
            return """
                <section id="summary" class="summary failed">
                  <p class="summary-label">\(escape(String(localized: "Kurz gesagt")))</p>
                  <p id="summary-text">\(escape(message))</p>
                  \(action)
                </section>
                """
        case .pending(nil): (text, isPending) = ("<span class=\"line\"></span><span class=\"line\"></span><span class=\"line short\"></span>", true)
        case .pending(let partial?): (text, isPending) = (escape(partial), false)
        case .text(let summary): (text, isPending) = (escape(summary), false)
        }
        return """
            <section id="summary" class="summary\(isPending ? " pending" : "")">
              <p class="summary-label">\(escape(String(localized: "Kurz gesagt")))</p>
              <p id="summary-text">\(text)</p>
              <p class="summary-note">\(escape(String(localized: "Automatisch erstellt · kann Fehler enthalten")))</p>
            </section>
            """
    }

    /// Aktualisiert den Text von „Kurz gesagt“ ohne Neuladen der Seite (läuft in der App-eigenen JavaScript-Welt).
    static let updateSummaryScript = """
        const block = document.getElementById('summary');
        const text = document.getElementById('summary-text');
        if (block && text) { text.textContent = summary; block.classList.remove('pending'); }
        """

    static let removeSummaryScript = "document.getElementById('summary')?.remove();"

    /// Ersetzt den ganzen Block „Kurz gesagt“ (Argument `html`), etwa durch Fehlerhinweis oder Ladeanzeige.
    static let replaceSummaryScript = """
        const block = document.getElementById('summary');
        if (block) { block.outerHTML = html; }
        """

    private static func relatedItem(_ item: ArticleItem) -> String {
        let label = "<span class=\"source\">\(escape(item.source.title))</span> \(escape(item.article.title))"
        guard let url = item.article.url else { return "<li>\(label)</li>" }
        return "<li><a href=\"\(escape(url.absoluteString))\">\(label)</a></li>"
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Lebendig: warmer Akzent, runde Überschriften, „Kurz gesagt“ mit Verlaufsrand.
    private static let vividCSS = """
    :root { --accent: #E8492A; }
    @media (prefers-color-scheme: dark) { :root { --accent: #FF7A59; } }
    h1, h2, h3, .source, .summary-label { font-family: ui-rounded, -apple-system, system-ui; }
    h1 { font-weight: 800; }
    .summary { background: linear-gradient(135deg, rgba(255,138,61,0.14), rgba(255,61,119,0.10), rgba(123,77,255,0.12));
      border: 1px solid rgba(255,61,119,0.25); border-radius: 20px; }
    blockquote { border-left-color: #FF3D77; }
    """

    private static let css = """
    :root { color-scheme: light dark; --accent: #3B6F8F; --muted: #6b6b70; }
    @media (prefers-color-scheme: dark) { :root { --accent: #7FB3D5; --muted: #98989f; } }
    /* Nichts darf breiter sein als der Bildschirm – sonst wackelt die Seite seitlich, und dahinter
       erscheint ein dunkler Rand. Canvas färbt auch die Fläche hinter der Seite passend ein. */
    html { -webkit-text-size-adjust: 100%; background: Canvas; overflow-x: hidden; overscroll-behavior-x: none; }
    body { background: Canvas; overflow-x: hidden; }
    *, *::before, *::after { box-sizing: border-box; max-width: 100%; }
    img[align], img[hspace], img[vspace] { float: none; margin: 0 0 0.6em; }
    p, li, a, h1, h2, h3 { overflow-wrap: anywhere; }
    body {
      font: -apple-system-body;
      font-family: -apple-system, system-ui;
      line-height: 1.6;
      margin: 0 auto;
      padding: 20px 20px 60px;
      max-width: 42em;
      overflow-wrap: break-word;
    }
    header { margin-bottom: 1.5em; }
    .source { color: var(--accent); font-weight: 600; font-size: 0.85em; margin: 0 0 0.4em; text-transform: uppercase; letter-spacing: 0.04em; }
    h1 { font-size: 1.6em; line-height: 1.25; margin: 0 0 0.4em; }
    .byline { color: var(--muted); font-size: 0.85em; margin: 0; }
    a { color: var(--accent); }
    img, video, iframe, figure { max-width: 100%; height: auto; }
    img { border-radius: 8px; }
    figure { margin: 1.5em 0; }
    figcaption { color: var(--muted); font-size: 0.85em; margin-top: 0.4em; }
    blockquote { border-left: 3px solid var(--accent); margin: 1.2em 0; padding: 0 0 0 1em; color: var(--muted); }
    pre, code { font-family: ui-monospace, monospace; font-size: 0.9em; }
    pre { overflow-x: auto; padding: 12px; border-radius: 8px; background: rgba(127,127,127,0.12); }
    table { border-collapse: collapse; display: block; overflow-x: auto; }
    td, th { border: 1px solid rgba(127,127,127,0.3); padding: 4px 8px; }
    .summary { background: rgba(59,111,143,0.08); border-radius: 14px; padding: 14px 16px; margin: 0 0 1.6em; }
    @media (prefers-color-scheme: dark) { .summary { background: rgba(127,179,213,0.12); } }
    .summary-label { color: var(--accent); font-weight: 600; font-size: 0.8em; text-transform: uppercase; letter-spacing: 0.04em; margin: 0 0 0.4em; }
    #summary-text { margin: 0; line-height: 1.5; }
    .summary-note { color: var(--muted); font-size: 0.75em; margin: 0.6em 0 0; }
    .summary.failed #summary-text { color: var(--muted); }
    .summary-retry { display: inline-block; margin-top: 0.75em; padding: 0.45em 1.1em; border-radius: 999px;
      background: var(--accent); color: #fff; font-weight: 600; font-size: 0.9em; text-decoration: none; }
    .summary .line { display: block; height: 0.8em; margin: 0.45em 0; border-radius: 4px;
      background: linear-gradient(90deg, rgba(127,127,127,0.12), rgba(127,127,127,0.28), rgba(127,127,127,0.12));
      background-size: 200% 100%; animation: shimmer 1.4s ease-in-out infinite; }
    .summary .line.short { width: 60%; }
    @keyframes shimmer { from { background-position: 100% 0; } to { background-position: -100% 0; } }
    .hint { color: var(--muted); font-size: 0.9em; font-style: italic; margin-top: 2em; }
    .related { margin-top: 2.5em; border-top: 1px solid rgba(127,127,127,0.25); padding-top: 1em; }
    .related h2 { font-size: 0.95em; color: var(--muted); margin: 0 0 0.6em; }
    .related ul { list-style: none; padding: 0; margin: 0; }
    .related li { margin: 0 0 0.8em; line-height: 1.4; }
    .related a { text-decoration: none; color: inherit; }
    .related .source { display: block; font-size: 0.75em; margin: 0 0 0.1em; }
    """
}
