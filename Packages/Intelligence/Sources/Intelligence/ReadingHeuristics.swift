import Foundation

/// Misst, wie lange ein Artikel wirklich zu sehen war – Sperrbildschirm und Hintergrund zählen nicht.
public struct ReadingClock: Sendable {
    private var total: TimeInterval = 0
    private var runningSince: Date?

    public init() {}

    public mutating func setRunning(_ isRunning: Bool, at now: Date = .now) {
        if isRunning {
            runningSince = runningSince ?? now
        } else {
            total = elapsed(at: now)
            runningSince = nil
        }
    }

    public func elapsed(at now: Date = .now) -> TimeInterval {
        total + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }
}

public enum ReadingHeuristics {
    /// Durchschnittliche Lesegeschwindigkeit in Wörtern pro Minute.
    public static let wordsPerMinute = 200.0

    public static func readingTime(wordCount: Int) -> TimeInterval {
        Double(wordCount) / wordsPerMinute * 60
    }

    /// Ein Artikel gilt als gelesen, wenn mindestens die Hälfte der geschätzten Lesezeit (mindestens 20 s) verweilt wurde –
    /// oder wenn bis zum Ende gescrollt und dabei nicht nur überflogen wurde.
    public static func isReadComplete(dwellSeconds: TimeInterval, wordCount: Int, reachedEnd: Bool = false) -> Bool {
        let expected = readingTime(wordCount: wordCount)
        if reachedEnd && dwellSeconds >= max(10, expected * 0.25) { return true }
        return dwellSeconds >= max(20, expected * 0.5)
    }
}
