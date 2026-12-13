import Intelligence
import Storage
import SwiftUI

extension BriefingItem {
    var reason: BriefingReason? {
        BriefingReason(kind: briefingEntry.reasonKind, value: briefingEntry.reasonValue)
    }
}

extension BriefingReason {
    /// Kurzer, verständlicher Satz für „Warum sehe ich das?“.
    func text(sourceTitle: String) -> Text {
        switch self {
        case .sourcesReporting(let count): Text("\(count) Quellen berichten")
        case .overview: Text("Aus deinen Überblicksquellen")
        case .matchesInterest(let interest): Text("Passt zu \(interest)")
        case .matchesReading: Text("Ähnlich zu dem, was du liest")
        case .frequentlyRead: Text("Du liest \(sourceTitle) oft")
        case .fresh: Text("Gerade erschienen")
        case .highlight: Text("Herausragend bei \(sourceTitle)")
        case .travel(let count) where count > 1: Text("\(count) Quellen berichten")
        case .travel: Text("Vom Reiseziel")
        case .leading(let count) where count > 1: Text("Oben bei \(count) Redaktionen")
        case .leading: Text("Oben bei \(sourceTitle)")
        case .aboutDestination: Text("Aus deinen Quellen zu Hause")
        }
    }

    /// Symbol, das den Grund auf einen Blick zeigt.
    var symbol: String {
        switch self {
        case .sourcesReporting: "square.stack"
        case .overview: "newspaper"
        case .matchesInterest: "sparkles"
        case .matchesReading: "book"
        case .frequentlyRead: "heart"
        case .fresh: "clock"
        case .highlight: "star"
        case .travel(let count): count > 1 ? "square.stack" : "airplane"
        case .leading: "arrow.up.to.line"
        case .aboutDestination: "house"
        }
    }
}
