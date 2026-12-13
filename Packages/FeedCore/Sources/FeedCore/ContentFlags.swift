import Foundation

/// Erkennt Werbung und Bezahlartikel an dem, was der Feed selbst verrät (Titel, Kategorien, URL).
/// Die Muster stammen aus echten Feeds; Bezahlartikel großer Verlage (SPIEGEL, ZEIT, SZ …) sind im Feed
/// nicht markiert – die erkennt erst `PaywallDetector` auf der Artikelseite.
public struct ContentFlags: Sendable, Hashable {
    /// Anzeige, Sponsoring, Advertorial oder Deal-/Affiliate-Beitrag.
    public var isSponsored: Bool
    /// Nur mit Abo lesbar.
    public var isPaywalled: Bool
    /// Kein eigener Artikel: Sendung, Video oder Ticker-Übersicht mit kaum Text.
    public var isNonArticle: Bool
    /// Welt, Sport oder Unterhaltung laut Rubrik – in den Feeds von Reisezielen keine Nachricht von dort
    /// (siehe `LocalNews`). Kommt nicht in „Das Wichtigste vor Ort“.
    public var isNotLocalNews: Bool
    /// Sport oder Unterhaltung laut Rubrik – auch aus den Quellen zu Hause nichts für „Das Wichtigste vor Ort“.
    public var isSoftNews: Bool

    public init(isSponsored: Bool = false, isPaywalled: Bool = false, isNonArticle: Bool = false, isNotLocalNews: Bool = false,
                isSoftNews: Bool = false) {
        self.isSponsored = isSponsored
        self.isPaywalled = isPaywalled
        self.isNonArticle = isNonArticle
        self.isNotLocalNews = isNotLocalNews
        self.isSoftNews = isSoftNews
    }

    /// - Parameter wordCount: Länge des Feed-Texts; ohne Angabe wird „kein Artikel“ nicht geprüft.
    public static func detect(title: String, categories: [String] = [], url: URL? = nil, wordCount: Int? = nil) -> ContentFlags {
        let title = title.trimmingCharacters(in: .whitespaces).lowercased()
        let categories = Set(categories.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let path = url?.path().lowercased() ?? ""

        let isSponsored = sponsoredPrefixes.contains { title.hasPrefix($0) }
            || !categories.isDisjoint(with: sponsoredCategories)
            || sponsoredPathFragments.contains { path.contains($0) }

        let isPaywalled = paywallTitle(title)
            || !categories.isDisjoint(with: paywallCategories)
            || paywallPathFragments.contains { path.contains($0) }

        let isNonArticle = wordCount.map { nonArticle(title: title, path: path, wordCount: $0) } ?? false

        return ContentFlags(isSponsored: isSponsored, isPaywalled: isPaywalled, isNonArticle: isNonArticle,
                            isNotLocalNews: LocalNews.isNotLocal(categories: categories, path: path),
                            isSoftNews: LocalNews.isSoft(categories: categories, path: path))
    }

    // MARK: - Kein Artikel

    /// Einträge mit kaum Text, die auf eine Sendung, ein Video oder eine Übersicht zeigen
    /// (ZDFheute „Schlagzeilen“, tagesschau „tagesthemen“) – der Lesemodus fände dort nichts.
    /// Wiederkehrende Titel erkennt zusätzlich die Datenbank beim Speichern.
    static func nonArticle(title: String, path: String, wordCount: Int) -> Bool {
        guard wordCount < 30 else { return false }
        if nonArticlePathFragments.contains(where: { path.contains($0) }) { return true }
        // Rubrik- oder Startseite statt Artikel: „/pressemitteilungen/“, „/“ – ohne Slug mit Bindestrich oder Kennung.
        let segments = path.split(separator: "/")
        if segments.count <= 1, !(segments.first?.contains { $0 == "-" || $0.isNumber } ?? false), !path.isEmpty {
            return true
        }
        // Ein, zwei Wörter sind keine Schlagzeile, sondern der Name einer Rubrik oder Sendung.
        return title.split(whereSeparator: \.isWhitespace).count <= 2
    }

    static let nonArticlePathFragments = [
        "/newsticker/", "/video-", "/videos/", "/sendung", "/sendungen/", "/podcast/", "/audio-",
        "_in_100_sekunden", "/livestream",
    ]

    // MARK: - Werbung

    /// Golem „Anzeige:“, Daring Fireball „[Sponsor]“, Swift by Sundell „Sponsored:“, 9to5Mac „Deals:“,
    /// heise-Eigenwerbung für Workshops und Konferenzen „heise-Angebot:“ …
    static let sponsoredPrefixes = [
        "anzeige:", "anzeige |", "anzeige -", "anzeige –", "[anzeige]", "(anzeige)", "heise-angebot:",
        "werbung:", "[werbung]", "(werbung)", "advertorial", "sponsored:", "sponsored post",
        "[sponsor]", "sponsor:", "promoted:", "deals:", "deal of the day",
    ]

    /// MacRumors und The Verge kennzeichnen Deal-Beiträge über die Kategorie.
    static let sponsoredCategories: Set = [
        "anzeige", "werbung", "sponsored", "sponsor", "advertorial", "deals", "angebote",
        "partner content", "paid post", "promoted", "commerce",
    ]

    /// Sponsoren-, Marktplatz- und Affiliate-Bereiche (u. a. heise „bestenlisten“).
    static let sponsoredPathFragments = [
        "/sponsor/", "/sponsors/", "/anzeige-", "/anzeige/", "/advertorial", "/deals/", "marktplatz", "/bestenlisten/",
    ]

    // MARK: - Bezahlschranke

    /// Marken mit Plus-Angebot: „heise+ |“, „(g+)“, „[GA+]“, „Welt+:“ … Bewusst eine feste Liste:
    /// Ein allgemeines „Wort+“ würde auch „Disney+: Preise steigen“ erwischen.
    static let paywallBrands = [
        "heise", "g", "golem", "ga", "spiegel", "s", "z", "zeit", "f", "faz", "sz", "welt", "bild", "stern", "taz",
        "nzz", "t3n", "ksta", "rp", "haz", "lvz", "wn", "mz", "shz", "ta", "h", "handelsblatt", "wiwo", "focus", "ct", "c't",
    ]

    static func paywallTitle(_ title: String) -> Bool {
        if title.hasPrefix("plus -") || title.hasPrefix("plus:") || title.hasPrefix("plus |")
            || title.hasPrefix("[plus]") || title.hasPrefix("(€)") || title.hasPrefix("[€]") || title.hasPrefix("t3n pro") {
            return true
        }
        for brand in paywallBrands {
            for opening in ["", "(", "["] {
                let marker = opening + brand + "+"
                guard title.hasPrefix(marker) else { continue }
                let rest = title.dropFirst(marker.count).drop(while: { $0 == " " })
                // Nach der Marke folgt ein Trenner oder die schließende Klammer.
                if opening.isEmpty ? rest.first.map({ "|:–-".contains($0) }) ?? false : rest.first.map({ ")]".contains($0) }) ?? false {
                    return true
                }
            }
        }
        return false
    }

    static let paywallCategories: Set = ["h_plus", "plus", "premium", "paid", "abo", "zplus", "spplus", "heise+", "paywall"]

    static let paywallPathFragments = ["/plus/", "/zplus/", "/premium/"]
}

/// Wie viele neue Artikel einer Quelle auf der Artikelseite geprüft werden. Quellen mit Bezahlartikeln komplett,
/// alle anderen stichprobenartig – bis feststeht, dass dort nichts zu finden ist.
public enum PaywallSampling {
    static let perRefresh = 3
    static let freeAfter = 12

    /// - Parameters:
    ///   - checked: Bisher geprüfte Artikel der Quelle.
    ///   - locked: Davon Bezahlartikel.
    public static func checks(checked: Int, locked: Int, pending: Int) -> Int {
        locked > 0 ? pending : min(pending, perRefresh, max(freeAfter - checked, 0))
    }
}

/// Erkennt Bezahlschranken auf der Artikelseite über strukturierte Daten.
/// SPIEGEL, ZEIT, SZ, heise, Tagesspiegel u. a. setzen `isAccessibleForFree` (schema.org) auf jeder Artikelseite.
public enum PaywallDetector {
    private static let marker = Data("isAccessibleForFree".utf8)

    /// Steht die Angabe samt Wert schon im geladenen Anfang der Seite?
    static func hasMarker(_ data: Data) -> Bool {
        guard let range = data.range(of: marker) else { return false }
        return data.endIndex - range.upperBound >= 512
    }

    /// `false` = Bezahlartikel, `true` = frei, `nil` = die Seite sagt nichts.
    public static func isAccessibleForFree(html: String) -> Bool? {
        var sawTrue = false
        for match in html.matches(of: /(?i)"isAccessibleForFree"\s*:\s*"?(true|false)"?/) {
            if match.1.lowercased() == "false" { return false }
            sawTrue = true
        }
        if html.firstMatch(of: /(?i)<meta[^>]+(?:property|name)\s*=\s*["']article:content_tier["'][^>]+content\s*=\s*["'](locked|metered)["']/) != nil {
            return false
        }
        return sawTrue ? true : nil
    }
}
