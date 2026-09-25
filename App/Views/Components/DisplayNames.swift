import Storage
import SwiftUI

extension SourceRole {
    var title: LocalizedStringKey {
        switch self {
        case .overview: "Überblick"
        case .interest: "Interesse"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .overview: "Liefert „Das Wichtigste“ – sortiert nach Wichtigkeit, nicht nach deinem Interesse."
        case .interest: "Liefert Artikel für „Für dich“."
        }
    }
}

extension SourceMode {
    var title: LocalizedStringKey {
        switch self {
        case .normal: "Normal"
        case .highlights: "Nur Highlights"
        }
    }
}

extension Velocity {
    var title: LocalizedStringKey {
        switch self {
        case .breaking: "Eilmeldung (3 Std.)"
        case .news: "Nachricht (8 Std.)"
        case .article: "Artikel (18 Std.)"
        case .essay: "Essay (3 Tage)"
        case .evergreen: "Zeitlos (7 Tage)"
        }
    }
}

extension SourceHealth {
    var title: LocalizedStringKey {
        switch self {
        case .healthy: "In Ordnung"
        case .stale: "Seit Langem nichts Neues"
        case .warning: "Zuletzt nicht erreichbar"
        case .error: "Wiederholt nicht erreichbar"
        }
    }

    var symbol: String? {
        switch self {
        case .healthy: nil
        case .stale: "moon.zzz"
        case .warning: "exclamationmark.triangle"
        case .error: "exclamationmark.octagon"
        }
    }

    var tint: Color {
        switch self {
        case .healthy, .stale: .secondary
        case .warning: .orange
        case .error: .red
        }
    }
}
