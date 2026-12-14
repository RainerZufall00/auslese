import Intelligence
import SwiftUI

/// Welche Version die Neuerungen beschreiben. Steht sie höher als die zuletzt gesehene, erscheint `WhatsNewView`
/// nach dem Update einmal; neu Eingerichtete sehen sie nicht (siehe `AppModel.hasCompletedOnboarding`).
enum WhatsNew {
    static let version = "1.2"
}

/// „Neu in Version 1.2“: einmal nach dem Update kurz durchklicken – Das Wichtigste, Vorlesen, Lesemodus, Urlaubsmodus.
struct WhatsNewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private var pages: [Page] {
        [
            Page(
                symbol: "sparkles",
                title: "Neu in Auslese \(WhatsNew.version)",
                text: "Vier Neuerungen, kurz durchgeklickt.",
                points: [
                    Point(symbol: "text.quote", text: "„Das Wichtigste“ – so, wie es die Redaktionen gewichten, auf Wunsch kurz zusammengefasst"),
                    Point(symbol: "waveform", text: "Vorlesen lassen, etwa nach dem Wecker"),
                    Point(symbol: "doc.plaintext", text: "Lesemodus – sagt, woran es hakt, und liest auch mit deinem Abo"),
                    Point(symbol: "airplane", text: "Urlaubsmodus – Nachrichten vom Reiseziel"),
                ]
            ),
            Page(
                symbol: "text.quote",
                title: "Das Wichtigste, neu gewichtet",
                text: "„Das Wichtigste“ folgt jetzt dem, was die Redaktionen deiner Hauptquellen oben führen. Ein Tipp auf „Kurz gefasst“ zeigt die Storys mit je drei, vier Sätzen – erstellt mit Apple Intelligence auf diesem Gerät, nichts verlässt es.",
                points: [
                    Point(symbol: "powerplug", text: "Liegt das iPhone nachts am Ladekabel, sind die Zusammenfassungen morgens schon fertig."),
                    Point(symbol: "newspaper", text: "Welche Quellen sie anführen, wählst du unter Einstellungen → Briefing → Hauptquellen."),
                    Point(symbol: "exclamationmark.bubble", text: "Automatisch erstellt – kann Fehler enthalten. Ein Tipp öffnet den ganzen Artikel."),
                ],
                note: model.summarizer.status.isAvailable ? nil : "Braucht Apple Intelligence – auf diesem Gerät gerade nicht verfügbar."
            ),
            Page(
                symbol: "waveform",
                title: "Vorlesen lassen",
                text: "Sag „Tageslage aus Auslese“ – dann hörst du die Storys mit ihren Zusammenfassungen.",
                points: [
                    Point(symbol: "alarm", text: "In der App Kurzbefehle als Automation, etwa wenn der Wecker klingelt: Aktion „Tageslage vorlesen“."),
                    Point(symbol: "checkmark.circle", text: "Vorgelesen wird, was schon fertig ist – nichts muss erst warten."),
                ]
            ),
            Page(
                symbol: "doc.plaintext",
                title: "Lesemodus",
                text: "Lädt ein Artikel nicht vollständig, sagt der Reader jetzt, woran es liegt – Kurzmeldung, Cookie-Zustimmung, Bezahlartikel oder gesperrte Seite.",
                points: [
                    Point(symbol: "hand.raised", text: "Verlangt eine Seite eine Cookie-Zustimmung, stimmst du einmal selbst im Browser zu. Die App tut das nie von allein."),
                    Point(symbol: "person.badge.key", text: "Mit einem Abo: im Browser anmelden, dann lädt der Lesemodus auch Bezahlartikel – Einstellungen → Quellen → Quelle → Lesemodus."),
                    Point(symbol: "minus.circle", text: "Liefert eine Quelle zu wenig Text für eine Zusammenfassung, kannst du ihr direkt unter „Kurz gesagt“ entfolgen."),
                ]
            ),
            Page(
                symbol: "airplane",
                title: "Urlaubsmodus",
                text: "Wissen, was am Reiseziel los ist: Reiseziele und Zeitraum wählen – über 100 Länder, auch mehrere auf einer Reise.",
                points: [
                    Point(symbol: "arrow.left.arrow.right", text: "Oben im Briefing schaltest du zwischen Zuhause und Reise um – auf der Reise zwischen den Ländern."),
                    Point(symbol: "mappin.and.ellipse", text: "„Das Wichtigste vor Ort“ zeigt die lokalen Themen ohne Sport und Weltgeschehen – und was deine Quellen zu Hause über das Reiseland melden."),
                    Point(symbol: "translate", text: "Überschriften werden übersetzt, „Kurz gefasst“ gibt es auch vor Ort."),
                    Point(symbol: "exclamationmark.shield", text: "Mit den Reise- und Sicherheitshinweisen des Auswärtigen Amts."),
                ],
                action: .planTrip
            ),
        ]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $page.animation()) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                        PageView(page: page)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                footer
            }
            .toolbar {
                // Immer da, damit die Leiste beim Blättern nicht springt.
                ToolbarItem(placement: .topBarTrailing) {
                    Button(page < pages.count - 1 ? "Überspringen" : "Schließen") { dismiss() }
                }
            }
            .navigationDestination(for: Page.Action.self) { _ in
                TripView()
            }
        }
        .interactiveDismissDisabled(page < pages.count - 1)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(pages.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: index == page ? 22 : 8, height: 8)
                }
            }
            .accessibilityHidden(true)

            Button {
                if page < pages.count - 1 {
                    withAnimation { page += 1 }
                } else {
                    dismiss()
                }
            } label: {
                Text(page < pages.count - 1 ? "Weiter" : "Los geht’s")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: 520)
    }
}

private struct Point: Hashable {
    let symbol: String
    let text: LocalizedStringKey

    static func == (lhs: Point, rhs: Point) -> Bool { lhs.symbol == rhs.symbol }
    func hash(into hasher: inout Hasher) { hasher.combine(symbol) }
}

private struct Page {
    enum Action: Hashable {
        case planTrip
    }

    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    var points: [Point] = []
    var note: LocalizedStringKey?
    var action: Action?
}

private struct PageView: View {
    @Environment(\.appDesign) private var design
    let page: Page

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: page.symbol)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(iconBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 10) {
                    Text(page.title)
                        .font(.largeTitle.bold())
                    Text(page.text)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 18) {
                    ForEach(page.points, id: \.self) { point in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: point.symbol)
                                .font(.title3)
                                .foregroundStyle(.tint)
                                .frame(width: 30)
                                .accessibilityHidden(true)
                            Text(point.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 6)

                if let note = page.note {
                    Label(note, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                // In der Seite statt in der Fußleiste, damit deren Höhe beim Blättern gleich bleibt.
                if page.action == .planTrip {
                    NavigationLink(value: Page.Action.planTrip) {
                        Label("Reise planen", systemImage: "calendar.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var iconBackground: AnyShapeStyle {
        design == .vivid ? AnyShapeStyle(Vivid.gradient) : AnyShapeStyle(Color.accentColor)
    }
}
