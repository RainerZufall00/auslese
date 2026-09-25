import Foundation
import GRDB

public struct HygieneKey: Hashable, Sendable {
    public var sourceID: Int64
    public var kind: HygieneKind

    public init(sourceID: Int64, kind: HygieneKind) {
        self.sourceID = sourceID
        self.kind = kind
    }
}

extension AppDatabase {
    /// Vorschläge, die seit `date` erstellt wurden – egal ob offen oder erledigt –, damit nichts nervig wiederkehrt.
    public func hygieneKeys(createdSince date: Date) async throws -> Set<HygieneKey> {
        try await writer.read { db in
            let suggestions = try HygieneSuggestion
                .filter(HygieneSuggestion.Columns.createdAt >= date)
                .fetchAll(db)
            return Set(suggestions.map { HygieneKey(sourceID: $0.sourceID, kind: $0.kind) })
        }
    }

    public func insertHygieneSuggestions(_ suggestions: [HygieneSuggestion]) async throws {
        try await writer.write { db in
            for var suggestion in suggestions {
                try suggestion.insert(db)
            }
        }
    }

    public func observePendingHygieneSuggestions() -> DatabaseObservation<[HygieneSuggestionItem]> {
        observe { db in
            try HygieneSuggestion
                .filter(HygieneSuggestion.Columns.resolvedAt == nil)
                .including(required: HygieneSuggestion.source)
                .order(HygieneSuggestion.Columns.createdAt)
                .asRequest(of: HygieneSuggestionItem.self)
                .fetchAll(db)
        }
    }

    public func resolveHygieneSuggestion(id: Int64, as resolution: HygieneResolution, at date: Date = .now) async throws {
        try await writer.write { db in
            guard var suggestion = try HygieneSuggestion.fetchOne(db, id: id) else { return }
            suggestion.resolvedAt = date
            suggestion.resolution = resolution
            try suggestion.update(db)
        }
    }
}
