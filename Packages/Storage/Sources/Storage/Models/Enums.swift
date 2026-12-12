import Foundation
import GRDB

/// Welche Aufgabe eine Quelle im Briefing hat.
public enum SourceRole: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    /// Liefert „Das Wichtigste“ – sortiert nach Wichtigkeit, nicht nach Interesse.
    case overview
    /// Liefert Artikel für „Für dich“.
    case interest
}

public enum SourceMode: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    case normal
    /// Nur sehr relevante Artikel schaffen es ins Briefing.
    case highlights
}

public enum SourceHealth: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    case healthy
    /// Erreichbar, aber seit langem nichts Neues.
    case stale
    /// Einzelne Fehlschläge.
    case warning
    /// Wiederholte Fehlschläge.
    case error
}

/// Lebensdauer eines Artikels, bevor er still ins Archiv altert.
public enum Velocity: String, Codable, Sendable, CaseIterable, Comparable, DatabaseValueConvertible {
    case breaking
    case news
    case article
    case essay
    case evergreen

    public var lifetime: TimeInterval {
        switch self {
        case .breaking: 3 * 3600
        case .news: 8 * 3600
        case .article: 18 * 3600
        case .essay: 3 * 86400
        case .evergreen: 7 * 86400
        }
    }

    /// Die nächstlängere (positive Schritte) bzw. -kürzere Stufe, begrenzt auf den gültigen Bereich.
    public func shifted(by steps: Int) -> Velocity {
        let all = Velocity.allCases
        let index = all.firstIndex(of: self)! + steps
        return all[min(max(index, 0), all.count - 1)]
    }

    public static func < (lhs: Velocity, rhs: Velocity) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

public enum InteractionType: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    case impression
    case open
    case readComplete
    case save
    case share
    case moreLikeThis
    case lessLikeThis
}

public enum BriefingSection: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    case topStories
    /// „Vor Ort“ im Urlaubsmodus.
    case travel
    case forYou
    case more
}

public enum HygieneKind: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    /// Oft gezeigt, nie geöffnet.
    case unfollow
    /// Viele Artikel, selten gelesen.
    case highlightsOnly
    /// Lange nichts Neues oder dauerhafte Fehler.
    case remove
    /// Überblicksquelle wird kaum noch gelesen.
    case reviewOverview
}

public enum HygieneResolution: String, Codable, Sendable, DatabaseValueConvertible {
    case accepted
    case dismissed
}
