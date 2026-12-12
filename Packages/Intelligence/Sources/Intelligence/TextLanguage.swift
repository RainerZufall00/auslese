import NaturalLanguage

/// Erkennt die Sprache kurzer Texte (Überschrift plus Anriss) – auf dem Gerät, ohne Netz.
public struct TextLanguage {
    private let recognizer = NLLanguageRecognizer()

    public init() {}

    /// ISO-Code wie „de“ oder „en“; `nil`, wenn der Text zu kurz oder uneindeutig ist.
    public func code(of text: String) -> String? {
        recognizer.reset()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return language.rawValue
    }
}
