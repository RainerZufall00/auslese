import Foundation

/// Ein kleiner, lesbarer Auszug des Briefings für das Widget.
/// Die App schreibt ihn nach jeder Berechnung in den gemeinsamen App-Group-Container; das Widget liest nur diese Datei
/// und muss die Datenbank nie öffnen.
public struct WidgetSnapshot: Codable, Sendable, Hashable {
    public struct Item: Codable, Sendable, Hashable, Identifiable {
        public var articleID: Int64
        public var title: String
        public var source: String
        public var publishedAt: Date
        public var isPaywalled: Bool
        /// Anzahl Quellen, die über dieselbe Geschichte berichten.
        public var clusterSize: Int
        /// Zusammenfassung aus der Tageslage, falls schon erstellt.
        public var summary: String?

        public var id: Int64 { articleID }

        public init(articleID: Int64, title: String, source: String, publishedAt: Date, isPaywalled: Bool = false, clusterSize: Int = 1, summary: String? = nil) {
            self.articleID = articleID
            self.title = title
            self.source = source
            self.publishedAt = publishedAt
            self.isPaywalled = isPaywalled
            self.clusterSize = clusterSize
            self.summary = summary
        }
    }

    public var generatedAt: Date
    public var topStories: [Item]
    public var forYou: [Item]

    public init(generatedAt: Date, topStories: [Item], forYou: [Item]) {
        self.generatedAt = generatedAt
        self.topStories = topStories
        self.forYou = forYou
    }

    /// Erst „Das Wichtigste“, dann „Für dich“ – so viele, wie ins Widget passen.
    public func items(limit: Int) -> [Item] {
        Array((topStories + forYou).prefix(limit))
    }

    public static let appGroup = "group.app.auslese.Auslese"
    static let fileName = "widget-briefing.json"

    public static var defaultURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: fileName)
    }

    /// - Parameter includesSummaries: Nur wenn die Tageslage eingeschaltet ist, zeigt das Widget ihre Zusammenfassungen.
    public init(briefing: Briefing, limit: Int = 8, includesSummaries: Bool = false) {
        func item(_ entry: BriefingItem) -> Item? {
            guard let id = entry.article.id else { return nil }
            return Item(
                articleID: id,
                title: entry.article.title,
                source: entry.source.title,
                publishedAt: entry.article.publishedAt,
                isPaywalled: entry.article.isLocked(in: entry.source),
                clusterSize: entry.briefingEntry.clusterSize,
                summary: includesSummaries && entry.section == .topStories ? entry.article.summary : nil
            )
        }
        self.init(
            generatedAt: briefing.generatedAt ?? .now,
            topStories: briefing.topStories.prefix(limit).compactMap(item),
            forYou: briefing.forYou.prefix(limit).compactMap(item)
        )
    }

    public static func read(from url: URL? = defaultURL) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// - Returns: Ob sich der Inhalt geändert hat (nur dann lohnt es, das Widget neu zu laden).
    @discardableResult
    public func write(to url: URL? = defaultURL) throws -> Bool {
        guard let url else { return false }
        if let existing = Self.read(from: url), existing.topStories == topStories, existing.forYou == forYou {
            return false
        }
        try Self.encoder.encode(self).write(to: url, options: .atomic)
        return true
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
