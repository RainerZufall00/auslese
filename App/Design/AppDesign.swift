import SwiftUI
import UIKit

/// Zwei Gestaltungen zum Vergleichen: ruhig (Standard) und lebendig.
enum AppDesign: String, CaseIterable, Identifiable {
    case calm
    case vivid

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .calm: "Ruhig"
        case .vivid: "Lebendig"
        }
    }

    /// Alternatives App-Icon im Asset-Katalog; `nil` ist das Standard-Icon.
    var iconName: String? {
        switch self {
        case .calm: nil
        case .vivid: "AppIcon-Vivid"
        }
    }

    var accent: Color {
        switch self {
        case .calm: .accentColor
        case .vivid: Vivid.accent
        }
    }
}

extension EnvironmentValues {
    @Entry var appDesign: AppDesign = .calm
}

/// Farben und Formen der lebendigen Gestaltung.
enum Vivid {
    static let orange = Color(hex: 0xFF8A3D)
    static let pink = Color(hex: 0xFF3D77)
    static let violet = Color(hex: 0x7B4DFF)
    static let accent = Color(light: 0xE8492A, dark: 0xFF7A59)

    static let gradient = LinearGradient(colors: [orange, pink, violet], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Jede Quelle bekommt eine feste Erkennungsfarbe – stabil über App-Starts hinweg.
    static func color(forSource title: String) -> Color {
        let palette: [UInt32] = [0xFF6B3D, 0xE8367A, 0x8B5CF6, 0x2F80ED, 0x00A3A3, 0x1FA35B, 0xE0A100, 0xD9480F, 0x5B6CFF, 0xC2410C]
        let hash = title.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Color(hex: palette[Int(hash % UInt32(palette.count))])
    }

    static func greeting(at date: Date) -> LocalizedStringKey {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<11: "Guten Morgen"
        case 11..<17: "Guten Tag"
        case 17..<22: "Guten Abend"
        default: "Gute Nacht"
        }
    }

    /// Der Himmel zur Tageszeit – für die Begrüßung oben im Briefing.
    static func sky(at date: Date) -> [Color] {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<11: [Color(hex: 0xFFB36B), Color(hex: 0xFF6F91)]
        case 11..<17: [Color(hex: 0xFF8A3D), Color(hex: 0xFF3D77)]
        case 17..<22: [Color(hex: 0xFF5E62), Color(hex: 0x7B4DFF)]
        default: [Color(hex: 0x3A2A6B), Color(hex: 0x7B4DFF)]
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// SwiftUI löst die Farbe auch abseits des Main Threads auf (etwa beim Animieren) – daher `nonisolated`.
    nonisolated init(light: UInt32, dark: UInt32) {
        let provider: @Sendable (UITraitCollection) -> UIColor = { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor(dynamicProvider: provider))
    }
}

/// Symbol und Text dicht beieinander – in Listenzeilen rückt SwiftUI sie sonst weit auseinander.
struct CompactLabelStyle: LabelStyle {
    var spacing: CGFloat = 5

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
            configuration.title
        }
    }
}

extension LabelStyle where Self == CompactLabelStyle {
    static var compact: CompactLabelStyle { CompactLabelStyle() }
}
