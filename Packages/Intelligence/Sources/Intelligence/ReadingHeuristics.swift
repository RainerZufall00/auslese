import Foundation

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
