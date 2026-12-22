import Foundation
import Storage

/// Alles, was sich nach einem Gerätewechsel nicht von selbst wiederherstellt:
/// Quellen mit ihren Einstellungen, gewählte Interessen und Region, Briefing-Einstellungen und das gelernte Profil.
/// Artikel gehören nicht dazu – die kommen ohnehin neu aus den Feeds.
public struct BackupPayload: Codable, Sendable, Hashable {
    public static let currentVersion = 1

    public struct SourceEntry: Codable, Sendable, Hashable {
        public var feedURL: URL
        public var siteURL: URL?
        public var title: String
        public var role: SourceRole
        public var mode: SourceMode
        public var velocityOverride: Velocity?
        public var hasSubscription: Bool
        public var showsPaywalled: Bool?
        public var category: String?
    }

    public var version: Int
    public var createdAt: Date
    public var sources: [SourceEntry]
    public var interests: [String]
    public var region: String?
    /// Briefing-Einstellungen, von der App als JSON kodiert (dieses Paket kennt ihren Typ nicht).
    public var briefingConfiguration: Data?
    /// Das gelernte Interessenprofil (Embedding), damit die Personalisierung nicht bei null beginnt.
    public var interestProfile: [Float]?
    /// Ob der Abgleich zwischen Geräten an war – ein wiederhergestelltes Gerät macht dann gleich mit.
    public var syncEnabled: Bool?
    /// Woher das Backup stammt, etwa „iPad“ – zum Auseinanderhalten mehrerer Sicherungen.
    public var deviceName: String?

    public init(
        createdAt: Date = .now,
        sources: [Source],
        interests: [String],
        region: String?,
        briefingConfiguration: Data?,
        interestProfile: [Float]?,
        syncEnabled: Bool? = nil,
        deviceName: String? = nil
    ) {
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.sources = sources.map { source in
            SourceEntry(
                feedURL: source.feedURL,
                siteURL: source.siteURL,
                title: source.title,
                role: source.role,
                mode: source.mode,
                velocityOverride: source.velocityOverride,
                hasSubscription: source.hasSubscription,
                showsPaywalled: source.showsPaywalled,
                category: source.category
            )
        }
        self.interests = interests
        self.region = region
        self.briefingConfiguration = briefingConfiguration
        self.interestProfile = interestProfile
        self.syncEnabled = syncEnabled
        self.deviceName = deviceName
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> BackupPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupPayload.self, from: data)
    }
}

/// Ergebnis einer Wiederherstellung.
public struct RestoreSummary: Sendable, Hashable {
    public var addedSources: Int
    public var updatedSources: Int
    public var removedSources: Int

    public init(addedSources: Int, updatedSources: Int, removedSources: Int = 0) {
        self.addedSources = addedSources
        self.updatedSources = updatedSources
        self.removedSources = removedSources
    }
}

/// Was beim Ersetzen verloren ginge – für die Warnung vorher.
public struct RestoreLosses: Sendable, Hashable {
    /// Quellen auf diesem Gerät, die nicht im Backup stehen.
    public var sources: [Source]
    /// Gemerkte Artikel dieser Quellen.
    public var savedArticles: Int
}

extension AppDatabase {
    /// Stellt Quellen aus einem Backup wieder her. Vorhandene Quellen übernehmen die gesicherten Einstellungen.
    /// - Parameter replacing: `true` macht das Gerät zum Stand des Backups: Quellen, die dort fehlen, werden samt
    ///   ihrer Artikel entfernt, und das gesicherte Profil ersetzt das vorhandene. Nur nach ausdrücklicher Bestätigung.
    ///   `false` ergänzt nur – nichts wird gelöscht, ein vorhandenes Profil bleibt.
    @discardableResult
    public func restore(_ payload: BackupPayload, replacing: Bool = false, now: Date = .now) async throws -> RestoreSummary {
        let current = try await sources()
        let existing = Dictionary(uniqueKeysWithValues: current.map { ($0.feedURL, $0) })
        var summary = RestoreSummary(addedSources: 0, updatedSources: 0)

        if replacing {
            let kept = Set(payload.sources.map(\.feedURL))
            for source in current where !kept.contains(source.feedURL) {
                guard let id = source.id else { continue }
                try await deleteSource(id: id)
                summary.removedSources += 1
            }
        }

        for entry in payload.sources {
            if var source = existing[entry.feedURL] {
                source.title = entry.title
                source.role = entry.role
                source.mode = entry.mode
                source.velocityOverride = entry.velocityOverride
                source.hasSubscription = entry.hasSubscription
                source.showsPaywalled = entry.showsPaywalled ?? source.showsPaywalled
                source.category = entry.category ?? source.category
                try await updateSettings(of: source)
                summary.updatedSources += 1
            } else {
                try await insertSource(Source(
                    feedURL: entry.feedURL,
                    siteURL: entry.siteURL,
                    title: entry.title,
                    role: entry.role,
                    velocityOverride: entry.velocityOverride,
                    mode: entry.mode,
                    createdAt: now,
                    hasSubscription: entry.hasSubscription,
                    category: entry.category,
                    showsPaywalled: entry.showsPaywalled ?? false
                ))
                summary.addedSources += 1
            }
        }

        let hasProfile = try await interestProfile() != nil
        if let vector = payload.interestProfile, replacing || !hasProfile {
            // Beim Ersetzen zählt nur, was ab jetzt gelesen wird – sonst überdeckt das alte Lesen das gesicherte Profil.
            let lastID = replacing ? try await latestInteractionID() : 0
            try await saveInterestProfile(InterestProfile(vector: vector, lastInteractionID: lastID, updatedAt: now))
        }
        return summary
    }

    /// Was `restore(_:replacing: true)` entfernen würde.
    public func restoreLosses(_ payload: BackupPayload) async throws -> RestoreLosses {
        let kept = Set(payload.sources.map(\.feedURL))
        let removed = try await sources().filter { !kept.contains($0.feedURL) }
        let saved = try await savedArticleCount(sourceIDs: removed.compactMap(\.id))
        return RestoreLosses(sources: removed, savedArticles: saved)
    }
}
