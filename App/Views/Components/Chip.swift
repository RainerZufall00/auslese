import SwiftUI

/// Kleine Kapsel zum Auswählen – gefüllt, wenn gewählt.
struct Chip<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Content

    var body: some View {
        if isSelected {
            Button(action: action) { label().lineLimit(1) }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        } else {
            Button(action: action) { label().lineLimit(1) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        }
    }
}
