import Foundation

/// Fasst Artikel zusammen. Die App kennt nur dieses Protokoll – das Modell dahinter ist austauschbar.
public protocol Summarizer: Sendable {
    var status: SummarizerStatus { get }
    /// Liefert den bisher erzeugten Text, jeweils vollständig (nicht nur das neue Stück).
    func stream(_ input: SummaryInput) -> AsyncThrowingStream<String, any Error>
}

/// Ob Zusammenfassungen gerade möglich sind – und wenn nicht, warum.
public enum SummarizerStatus: Sendable, Hashable {
    case available
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unavailable

    public var isAvailable: Bool { self == .available }
}

/// Warum eine Zusammenfassung nicht geklappt hat. Die App fällt dann still auf den Teaser zurück.
public enum SummaryFailure: Error, Sendable, Hashable {
    /// Die Schutzmechanismen des Modells haben den Inhalt abgelehnt.
    case guardrail
    /// Die Sicherheitsprüfung des Modells war nicht geladen (z. B. im Hintergrund).
    case safetyCheckUnavailable
    /// Das Modell hat abgelehnt – mit seiner Begründung, falls es eine als Text geliefert hat.
    case refusal(String?)
    case contextTooLong
    /// Zu viele Anfragen – im Hintergrund drosselt iOS das Modell.
    case rateLimited
    case busy
    case timeout
    case unsupportedLanguage
    case assetsUnavailable
    case other(String)

    /// Kurzform für Protokolle und den Testbildschirm.
    public var label: String {
        switch self {
        case .guardrail: "Guardrail"
        case .safetyCheckUnavailable: "Sicherheitsprüfung nicht verfügbar"
        case .refusal(let text?): "Abgelehnt: „\(text)“"
        case .refusal: "Abgelehnt"
        case .contextTooLong: "Zu lang"
        case .rateLimited: "Gedrosselt"
        case .busy: "Belegt"
        case .timeout: "Zeitüberschreitung"
        case .unsupportedLanguage: "Sprache nicht unterstützt"
        case .assetsUnavailable: "Modell nicht geladen"
        case .other(let description): description
        }
    }
}

/// Für Tests und Geräte ohne Apple Intelligence.
public struct UnavailableSummarizer: Summarizer {
    public let status: SummarizerStatus

    public init(status: SummarizerStatus = .unavailable) {
        self.status = status
    }

    public func stream(_ input: SummaryInput) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { $0.finish(throwing: SummaryFailure.assetsUnavailable) }
    }
}
