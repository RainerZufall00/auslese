import Foundation
import Storage

/// Rendert einen Artikel als ruhige, lesbare HTML-Seite mit Systemschrift und Dark Mode.
enum ArticleHTML {
    static func render(_ article: Article, source: Source, siblings: [ArticleItem] = []) -> String {
        let date = article.publishedAt.formatted(date: .long, time: .shortened)
        let byline = [article.author, date].compactMap { $0 }.map(escape).joined(separator: " · ")
        let body = article.readableContent ?? article.excerpt.map { "<p>\(escape($0))</p>" } ?? ""
        let hint: String? = if article.isPaywalled && !source.hasSubscription {
            String(localized: "Dieser Artikel liegt hinter einer Bezahlschranke. Mit einem Abo liest du ihn vollständig über „Im Browser öffnen“.")
        } else if article.fullContent == nil && article.wordCount < 80 && article.url != nil {
            String(localized: "Der Feed liefert nur einen Anriss. Den vollständigen Artikel öffnest du über „Im Browser öffnen“.")
        } else {
            nil
        }
        let fallback = hint.map { "<p class=\"hint\">\(escape($0))</p>" } ?? ""
        let related = siblings.isEmpty ? "" : """
            <section class="related">
              <h2>\(escape(String(localized: "Auch berichtet von")))</h2>
              <ul>\(siblings.map(relatedItem).joined())</ul>
            </section>
            """

        return """
        <!doctype html>
        <html lang="de">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data:; media-src https:; style-src 'unsafe-inline'; frame-src https:">
        <style>\(css)</style>
        </head>
        <body>
        <header>
          <p class="source">\(escape(source.title))</p>
          <h1>\(escape(article.title))</h1>
          <p class="byline">\(byline)</p>
        </header>
        <article>\(body)</article>
        \(fallback)
        \(related)
        </body>
        </html>
        """
    }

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

    private static let css = """
    :root { color-scheme: light dark; --accent: #3B6F8F; --muted: #6b6b70; }
    @media (prefers-color-scheme: dark) { :root { --accent: #7FB3D5; --muted: #98989f; } }
    html { -webkit-text-size-adjust: 100%; }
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
    .hint { color: var(--muted); font-size: 0.9em; font-style: italic; margin-top: 2em; }
    .related { margin-top: 2.5em; border-top: 1px solid rgba(127,127,127,0.25); padding-top: 1em; }
    .related h2 { font-size: 0.95em; color: var(--muted); margin: 0 0 0.6em; }
    .related ul { list-style: none; padding: 0; margin: 0; }
    .related li { margin: 0 0 0.8em; line-height: 1.4; }
    .related a { text-decoration: none; color: inherit; }
    .related .source { display: block; font-size: 0.75em; margin: 0 0 0.1em; }
    """
}
