import Foundation

public struct OPMLOutline: Sendable, Hashable {
    public var title: String
    public var feedURL: URL
    public var siteURL: URL?

    public init(title: String, feedURL: URL, siteURL: URL? = nil) {
        self.title = title
        self.feedURL = feedURL
        self.siteURL = siteURL
    }
}

public enum OPMLError: Error, LocalizedError {
    case invalidDocument

    public var errorDescription: String? { String(localized: "Die Datei ist keine gültige OPML-Datei.") }
}

/// Import und Export von Abos im OPML-Format.
public enum OPML {
    /// Liest alle Feed-Outlines, auch aus verschachtelten Ordnern. Doppelte Feeds werden ignoriert.
    public static func parse(_ data: Data) throws -> [OPMLOutline] {
        let delegate = OutlineCollector()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), delegate.sawOPML else { throw OPMLError.invalidDocument }
        return delegate.outlines
    }

    public static func export(_ outlines: [OPMLOutline], title: String = "Abonnements", date: Date = .now) -> String {
        let body = outlines.map { outline in
            var attributes = [
                "type": "rss",
                "text": outline.title,
                "title": outline.title,
                "xmlUrl": outline.feedURL.absoluteString,
            ]
            if let siteURL = outline.siteURL { attributes["htmlUrl"] = siteURL.absoluteString }
            let rendered = attributes
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\"\(escape($0.value))\"" }
                .joined(separator: " ")
            return "    <outline \(rendered)/>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>\(escape(title))</title>
            <dateCreated>\(rfc822(date))</dateCreated>
          </head>
          <body>
        \(body.joined(separator: "\n"))
          </body>
        </opml>

        """
    }

    private static func rfc822(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.string(from: date)
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private final class OutlineCollector: NSObject, XMLParserDelegate {
    var outlines: [OPMLOutline] = []
    var sawOPML = false
    private var seen: Set<URL> = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        if elementName.lowercased() == "opml" { sawOPML = true }
        guard elementName.lowercased() == "outline" else { return }
        let lowercased = Dictionary(attributes.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        guard let feed = lowercased["xmlurl"].flatMap(URL.init(string:))?.upgradedToHTTPS,
              feed.scheme == "http" || feed.scheme == "https",
              seen.insert(feed).inserted
        else { return }
        let title = [lowercased["title"], lowercased["text"]]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        outlines.append(OPMLOutline(
            title: title ?? feed.host() ?? feed.absoluteString,
            feedURL: feed,
            siteURL: lowercased["htmlurl"].flatMap(URL.init(string:))
        ))
    }
}
