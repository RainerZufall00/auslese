import Foundation

/// Ist ein Feed wie eine Startseite nach Wichtigkeit sortiert oder einfach nach Zeit?
/// Gemessen über 70 Feeds (Dezember 2026): chronologische liegen bei 0–8 % vertauschter Paare, redaktionelle
/// (tagesschau, SPIEGEL-Startseite, BBC …) bei 17–55 %.
public enum FeedOrder {
    /// Ab diesem Anteil vertauschter Paare gilt ein Feed als redaktionell sortiert.
    static let editorialThreshold = 0.12
    /// Mit weniger Einträgen lässt sich die Sortierung nicht sicher erkennen.
    static let minimumItems = 6

    /// - Parameter dates: Erscheinungsdaten in der Reihenfolge des Feeds, oben zuerst.
    public static func isEditorial(dates: [Date]) -> Bool {
        guard dates.count >= minimumItems else { return false }
        var inverted = 0
        var pairs = 0
        for i in dates.indices {
            for j in dates.indices where j > i {
                pairs += 1
                // Ein älterer Eintrag steht über einem neueren.
                if dates[i] < dates[j] { inverted += 1 }
            }
        }
        return Double(inverted) / Double(pairs) >= editorialThreshold
    }
}
