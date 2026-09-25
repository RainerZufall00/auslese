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
        case .overview: Text("Aktuell bei \(sourceTitle), einer deiner Überblicksquellen")
        case .matchesInterest(let interest): Text("Passt zu \(interest)")
        case .matchesReading: Text("Ähnlich zu dem, was du liest")
        case .frequentlyRead: Text("Du liest \(sourceTitle) oft")
        case .fresh: Text("Gerade erschienen")
        case .highlight: Text("Herausragend bei \(sourceTitle)")
        }
    }
}
