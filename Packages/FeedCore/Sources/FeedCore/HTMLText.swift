import Foundation

/// Leichtgewichtige HTML-Hilfen ohne WebKit – ausreichend für Auszüge, Wortzahl und Suchindex.
public enum HTMLText {
    /// Reiner Text aus HTML: Tags entfernt, Entities dekodiert, Leerraum zusammengefasst.
    public static func plainText(from html: String) -> String {
        let withoutCode = html.replacing(/(?is)<(script|style|noscript)\b.*?<\/\1\s*>/, with: " ")

        var text = ""
        text.reserveCapacity(withoutCode.count)
        var insideTag = false
        for character in withoutCode {
            if insideTag {
                if character == ">" { insideTag = false }
            } else if character == "<" {
                insideTag = true
                text.append(" ")
            } else {
                text.append(character)
            }
        }
        return collapseWhitespace(decodeEntities(text))
    }

    /// Absätze als reiner Text – für Zusammenfassungen und die native Notfall-Darstellung.
    public static func paragraphs(from html: String) -> [String] {
        html.replacing(/(?i)<\/(p|h[1-6]|li|blockquote|figcaption|div)>|<br\s*\/?>/, with: "\n\n")
            .components(separatedBy: "\n\n")
            .map { plainText(from: $0).replacing(/\s([.,;:!?])/) { $0.output.1 } }
            .filter { !$0.isEmpty }
    }

    public static func excerpt(from html: String, maxLength: Int = 400) -> String {
        truncate(plainText(from: html), to: maxLength)
    }

    public static func wordCount(of text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// Kürzt an einer Wortgrenze und hängt „…“ an.
    public static func truncate(_ text: String, to maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let prefix = text.prefix(maxLength)
        let cut = prefix.lastIndex(where: \.isWhitespace) ?? prefix.endIndex
        return prefix[..<cut].trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Das erste Bild im HTML, relativ zu `baseURL` aufgelöst.
    public static func firstImageURL(in html: String, relativeTo baseURL: URL?) -> URL? {
        guard let match = html.firstMatch(of: /(?i)<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["']/) else { return nil }
        let source = decodeEntities(String(match.1))
        guard !source.hasPrefix("data:") else { return nil }
        return URL(string: source, relativeTo: baseURL)?.absoluteURL
    }

    /// Reinen Text so maskieren, dass er in HTML genau so erscheint.
    static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }

    /// Entschärft `<meta>` und `<base>` aus Feed-Inhalten: Per `<meta http-equiv="refresh">` könnte ein Feed den Reader sonst
    /// auf eine fremde Seite umleiten. Das Tag wird umbenannt statt entfernt, damit sich aus Resten kein neues ergibt.
    public static func withoutRedirects(_ html: String) -> String {
        html.replacing(/(?i)<(?=meta|base)/, with: "<x-")
    }

    static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let namedEntities: [Substring: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
        "eacute": "é", "egrave": "è", "aacute": "á", "agrave": "à", "ccedil": "ç",
        "ndash": "–", "mdash": "—", "hellip": "…", "laquo": "«", "raquo": "»",
        "bdquo": "„", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "sbquo": "‚",
        "euro": "€", "copy": "©", "reg": "®", "trade": "™", "middot": "·", "bull": "•", "shy": "",
    ]

    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(/&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});/) { match in
            let name = match.1
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                return UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) } ?? String(match.0)
            }
            if name.hasPrefix("#") {
                return UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) } ?? String(match.0)
            }
            return namedEntities[name] ?? String(match.0)
        }
    }
}
