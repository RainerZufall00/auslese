import FeedKit
import Foundation

public struct ParsedFeed: Sendable, Hashable {
    public var title: String?
    public var siteURL: URL?
    public var items: [ParsedItem]
}

public struct ParsedItem: Sendable, Hashable {
    public var guid: String
    public var url: URL?
    public var title: String
    public var author: String?
    /// HTML-Inhalt, so vollständig wie der Feed ihn liefert.
    public var contentHTML: String?
    /// Reiner Text, gekürzt.
    public var excerpt: String?
    public var imageURL: URL?
    public var publishedAt: Date?
    public var wordCount: Int
    /// Werbung / Bezahlartikel, soweit der Feed es verrät.
    public var flags: ContentFlags
}

public enum FeedParserError: Error, Equatable {
    case notAFeed
}

/// Übersetzt RSS, Atom, RDF und JSON Feed (via FeedKit) in ein einheitliches Modell.
public enum FeedParser {
    public static func isFeed(_ data: Data) -> Bool {
        (try? FeedType(data: trimmingLeadingWhitespace(data))) != nil
    }

    public static func parse(_ data: Data, feedURL: URL) throws -> ParsedFeed {
        let data = normalizingAuthors(normalizingDates(trimmingLeadingWhitespace(data)))
        guard isFeed(data) else { throw FeedParserError.notAFeed }
        let feed = try Feed(data: data)
        switch feed {
        case .rss(let rss):
            let channel = rss.channel
            let siteURL = resolve(channel?.link, against: feedURL)
            return ParsedFeed(
                title: clean(channel?.title),
                siteURL: siteURL,
                items: (channel?.items ?? []).compactMap { rssItem($0, base: siteURL ?? feedURL) }
            )
        case .rdf(let rdf):
            let siteURL = resolve(rdf.channel?.link, against: feedURL)
            return ParsedFeed(
                title: clean(rdf.channel?.title),
                siteURL: siteURL,
                items: (rdf.items ?? []).compactMap { rssItem($0, base: siteURL ?? feedURL) }
            )
        case .atom(let atom):
            let siteURL = alternateLink(atom.links, base: feedURL)
            return ParsedFeed(
                title: clean(atom.title?.text),
                siteURL: siteURL,
                items: (atom.entries ?? []).compactMap { atomEntry($0, base: siteURL ?? feedURL) }
            )
        case .json(let json):
            let siteURL = resolve(json.homePageURL, against: feedURL)
            return ParsedFeed(
                title: clean(json.title),
                siteURL: siteURL,
                items: (json.items ?? []).compactMap { jsonItem($0, base: siteURL ?? feedURL) }
            )
        }
    }

    // MARK: - Formate

    private static func rssItem(_ item: RSSFeedItem, base: URL) -> ParsedItem? {
        let url = resolve(item.link, against: base)
        let content = item.content?.encoded ?? item.description
        let image = item.media.flatMap(mediaImage)
            ?? imageEnclosure(item.enclosure, base: base)
        return makeItem(
            guid: item.guid?.text,
            url: url,
            title: item.title ?? item.dublinCore?.title,
            author: item.author ?? item.dublinCore?.creator,
            contentHTML: content,
            summaryHTML: item.description ?? content,
            imageURL: image,
            publishedAt: item.pubDate ?? item.dublinCore?.date,
            categories: (item.categories ?? []).compactMap(\.text) + [item.dublinCore?.subject].compactMap { $0 },
            base: base
        )
    }

    private static func atomEntry(_ entry: AtomFeedEntry, base: URL) -> ParsedItem? {
        let url = alternateLink(entry.links, base: base)
        var content = entry.content?.text
        if entry.content?.attributes?.type == "text", let text = content {
            content = "<p>\(HTMLText.escape(text))</p>"
        }
        let summary = entry.summary?.text.map { entry.summary?.attributes?.type == "text" ? HTMLText.escape($0) : $0 } ?? entry.media?.group?.description?.text
        return makeItem(
            guid: entry.id,
            url: url,
            title: entry.title,
            author: entry.authors?.first?.name,
            contentHTML: content ?? summary,
            summaryHTML: summary ?? content,
            imageURL: entry.media.flatMap(mediaImage),
            publishedAt: entry.published ?? entry.updated,
            categories: (entry.categories ?? []).compactMap { $0.attributes?.term ?? $0.attributes?.label },
            base: base
        )
    }

    private static func jsonItem(_ item: JSONFeedItem, base: URL) -> ParsedItem? {
        let content = item.contentHtml ?? item.contentText.map { "<p>\(HTMLText.escape($0))</p>" }
        return makeItem(
            guid: item.id,
            url: resolve(item.url ?? item.externalURL, against: base),
            title: item.title,
            author: item.authors?.first?.name ?? item.author?.name,
            contentHTML: content,
            summaryHTML: item.summary ?? content,
            imageURL: resolve(item.image ?? item.bannerImage, against: base),
            publishedAt: item.datePublished ?? item.dateModified,
            categories: item.tags ?? [],
            base: base
        )
    }

    // MARK: - Gemeinsam

    private static func makeItem(
        guid: String?,
        url: URL?,
        title: String?,
        author: String?,
        contentHTML: String?,
        summaryHTML: String?,
        imageURL: URL?,
        publishedAt: Date?,
        categories: [String],
        base: URL
    ) -> ParsedItem? {
        var contentText = contentHTML.map(HTMLText.plainText) ?? ""
        var summaryText = summaryHTML.map(HTMLText.plainText) ?? contentText
        // Manche CMS schreiben leere Felder als „None“ oder „null“ in den Feed.
        if placeholderTexts.contains(contentText) { contentText = "" }
        if placeholderTexts.contains(summaryText) || summaryText.isEmpty { summaryText = contentText }
        // Mastodon und Bluesky liefern keine Titel – dann trägt der Textanfang.
        let resolvedTitle = clean(title.map(HTMLText.plainText)) ?? clean(HTMLText.truncate(summaryText, to: 120))
        guard let resolvedTitle else { return nil }

        let identity = clean(guid) ?? url?.absoluteString ?? "\(resolvedTitle)|\(publishedAt?.timeIntervalSince1970 ?? 0)"
        return ParsedItem(
            guid: identity,
            url: url,
            title: resolvedTitle,
            author: clean(author),
            contentHTML: clean(contentHTML),
            excerpt: clean(HTMLText.truncate(summaryText, to: 400)),
            imageURL: imageURL ?? contentHTML.flatMap { HTMLText.firstImageURL(in: $0, relativeTo: base) },
            publishedAt: publishedAt,
            wordCount: HTMLText.wordCount(of: contentText),
            flags: ContentFlags.detect(
                title: resolvedTitle,
                categories: categories,
                url: url,
                wordCount: max(HTMLText.wordCount(of: contentText), HTMLText.wordCount(of: summaryText))
            )
        )
    }

    private static let placeholderTexts: Set = ["None", "none", "null", "undefined", "NaN"]

    private static func mediaImage(_ media: Media) -> URL? {
        let thumbnails = (media.thumbnails ?? []) + (media.group?.thumbnails ?? [])
        if let url = thumbnails.lazy.compactMap({ $0.attributes?.url }).first {
            return URL(string: url)
        }
        let contents = (media.contents ?? []) + (media.group?.contents ?? [])
        let image = contents.first { content in
            content.attributes?.medium == "image" || content.attributes?.type?.hasPrefix("image/") == true
        }
        return image?.attributes?.url.flatMap(URL.init(string:))
    }

    private static func imageEnclosure(_ enclosure: RSSFeedEnclosure?, base: URL) -> URL? {
        guard let attributes = enclosure?.attributes, attributes.type?.hasPrefix("image/") == true else { return nil }
        return resolve(attributes.url, against: base)
    }

    private static func alternateLink(_ links: [AtomFeedLink]?, base: URL) -> URL? {
        let links = links ?? []
        let alternate = links.first { ($0.attributes?.rel ?? "alternate") == "alternate" } ?? links.first
        return resolve(alternate?.attributes?.href, against: base)
    }

    /// Manche Feeds (z. B. Funke: „Fri, 25 Sept 2026“) schreiben Monate mit vier Buchstaben. FeedKit verwirft dann
    /// den ganzen Feed – darum werden RFC-822-Daten vorher auf die üblichen drei Buchstaben gebracht.
    static func normalizingDates(_ data: Data) -> Data {
        guard var text = String(data: data, encoding: .utf8), text.contains("Sept ") || text.contains("June ") || text.contains("July ") else {
            return data
        }
        text = text.replacing(/(<(?:pubDate|lastBuildDate|dc:date)>[^<]*?\d{1,2} )(Sept|June|July)( \d{4})/) { match in
            "\(match.1)\(match.2.prefix(3))\(match.3)"
        }
        return Data(text.utf8)
    }

    /// Manche Feeds (z. B. Filmstarts) schreiben den Autor als leeres Element mit Attributen:
    /// `<author name="…" url="…"/>`. FeedKit erwartet Text und verwirft sonst den ganzen Feed.
    static func normalizingAuthors(_ data: Data) -> Data {
        guard var text = String(data: data, encoding: .utf8), text.contains("<author "), text.contains("/>") else {
            return data
        }
        text = text.replacing(/<author\s[^>]*?\/>/) { match in
            let name = match.output.firstMatch(of: /\sname="([^"]*)"/)?.output.1 ?? ""
            return "<author>\(name)</author>"
        }
        return Data(text.utf8)
    }

    /// Manche Server (oft WordPress) liefern Leerraum vor der XML-Deklaration – das ist ungültiges XML.
    static func trimmingLeadingWhitespace(_ data: Data) -> Data {
        guard let index = data.firstIndex(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) else { return data }
        return index == data.startIndex ? data : Data(data[index...])
    }

    static func resolve(_ string: String?, against base: URL) -> URL? {
        guard let string = clean(string) else { return nil }
        guard let url = URL(string: string, relativeTo: base)?.absoluteURL,
              url.scheme == "http" || url.scheme == "https"
        else { return nil }
        return url
    }

    private static func clean(_ string: String?) -> String? {
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
