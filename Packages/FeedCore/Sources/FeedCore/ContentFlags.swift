import Foundation

/// Erkennt Werbung und Bezahlartikel an dem, was der Feed selbst verrät (Titel, Kategorien, URL).
/// Die Muster stammen aus echten Feeds; Bezahlartikel großer Verlage (SPIEGEL, ZEIT, SZ …) sind im Feed
/// nicht markiert – die erkennt erst `PaywallDetector` auf der Artikelseite.
public struct ContentFlags: Sendable, Hashable {
    /// Anzeige, Sponsoring, Advertorial oder Deal-/Affiliate-Beitrag.
    public var isSponsored: Bool
    /// Nur mit Abo lesbar.
    public var isPaywalled: Bool

    public init(isSponsored: Bool = false, isPaywalled: Bool = false) {
        self.isSponsored = isSponsored
        self.isPaywalled = isPaywalled
    }

    public static func detect(title: String, categories: [String] = [], url: URL? = nil) -> ContentFlags {
        let title = title.trimmingCharacters(in: .whitespaces).lowercased()
        let categories = Set(categories.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let path = url?.path().lowercased() ?? ""

        let isSponsored = sponsoredPrefixes.contains { title.hasPrefix($0) }
            || !categories.isDisjoint(with: sponsoredCategories)
            || sponsoredPathFragments.contains { path.contains($0) }

        let isPaywalled = paywallTitle(title)
            || !categories.isDisjoint(with: paywallCategories)
            || paywallPathFragments.contains { path.contains($0) }

        return ContentFlags(isSponsored: isSponsored, isPaywalled: isPaywalled)
    }

    // MARK: - Werbung

    /// Golem „Anzeige:“, Daring Fireball „[Sponsor]“, Swift by Sundell „Sponsored:“, 9to5Mac „Deals:“ …
    static let sponsoredPrefixes = [
        "anzeige:", "anzeige |", "anzeige -", "anzeige –", "[anzeige]", "(anzeige)",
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

/// Erkennt Bezahlschranken auf der Artikelseite über strukturierte Daten.
/// SPIEGEL, ZEIT, SZ, heise, Tagesspiegel u. a. setzen `isAccessibleForFree` (schema.org) auf jeder Artikelseite.
public enum PaywallDetector {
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
