import Storage
import SwiftUI
import UIKit

/// Eine Seite im Briefing-Tab: das Briefing selbst, alles Aktuelle oder ein Thema.
enum BriefingPage: Hashable {
    case briefing
    case all
    case topic(String)
}

/// Der Inhalt des Briefing-Tabs: die gewählte Seite. Die Themen liegen in einer Leiste links
/// (`TopicDrawer`), die man vom linken Rand hereinzieht oder oben links öffnet.
struct BriefingPager: View {
    @Environment(AppModel.self) private var model
    @Binding var page: BriefingPage
    @Binding var selection: Int64?
    /// 0 = Themenleiste zu, 1 = offen.
    @Binding var drawerProgress: CGFloat

    var body: some View {
        content
            .id(page)
            .gesture(EdgePan { translation, phase in
                switch phase {
                case .changed:
                    drawerProgress = min(max(translation / TopicDrawer.width, 0), 1)
                case .ended(let velocity):
                    withAnimation(.snappy) {
                        drawerProgress = drawerProgress > 0.35 || velocity > 400 ? 1 : 0
                    }
                }
            })
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Themen", systemImage: "line.3.horizontal") {
                        withAnimation(.snappy) { drawerProgress = 1 }
                    }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .briefing:
            BriefingView(selection: $selection) {
                withAnimation { page = .all }
            }
        case .all:
            ArticleListView(kind: .current, selection: $selection)
                .refreshable { await model.refresh() }
        case .topic(let id):
            ArticleListView(kind: .category(id), selection: $selection)
                .refreshable { await model.refresh() }
        }
    }
}

/// Die Themenleiste: Briefing, Alle und die Themen der eigenen Quellen. Liegt über allem und schiebt sich
/// von links herein; zu durch Tippen daneben oder Zurückwischen.
struct TopicDrawer: View {
    static let width: CGFloat = 300

    @Environment(AppModel.self) private var model
    @Environment(\.appDesign) private var design
    @Binding var progress: CGFloat
    @Binding var page: BriefingPage
    @State private var topics: [String] = []
    @State private var dragStart: CGFloat?

    var body: some View {
        ZStack(alignment: .leading) {
            Color.black
                .opacity(0.3 * progress)
                .ignoresSafeArea()
                .onTapGesture { close() }

            panel
                .frame(width: Self.width)
                .frame(maxHeight: .infinity)
                .background(.background)
                .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.18 * progress), radius: 20, x: 4)
                .ignoresSafeArea(edges: .vertical)
                .offset(x: (progress - 1) * (Self.width + 30))
        }
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    let start = dragStart ?? progress
                    dragStart = start
                    progress = min(max(start + value.translation.width / Self.width, 0), 1)
                }
                .onEnded { value in
                    dragStart = nil
                    withAnimation(.snappy) {
                        progress = progress < 0.65 || value.predictedEndTranslation.width < -120 ? 0 : 1
                    }
                }
        )
        .allowsHitTesting(progress > 0)
        .accessibilityHidden(progress == 0)
        .task {
            do {
                for try await sources in model.database.observeSources() {
                    topics = model.browsableTopics(of: sources)
                    if case .topic(let id) = page, !topics.contains(id) { page = .briefing }
                }
            } catch {}
        }
    }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                row(.briefing, title: "Briefing", systemImage: "sun.horizon")
                row(.all, title: "Alle Artikel", systemImage: "list.bullet")

                if !topics.isEmpty {
                    Text("Themen")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.top, 20)
                        .padding(.bottom, 4)
                    ForEach(topics, id: \.self) { id in
                        row(.topic(id), title: model.categoryTitle(id), systemImage: model.categorySymbol(id))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .safeAreaPadding(.top, 50)
        .safeAreaPadding(.bottom, 20)
    }

    private func row(_ target: BriefingPage, title: String, systemImage: String) -> some View {
        let isSelected = page == target
        return Button {
            page = target
            close()
        } label: {
            Label(title, systemImage: systemImage)
                .font(.body.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.tint.opacity(0.12))
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func close() {
        withAnimation(.snappy) { progress = 0 }
    }
}

/// Vom linken Bildschirmrand nach rechts ziehen – wie die Systemgeste, verträgt sich mit Listen und Karussells.
private struct EdgePan: UIGestureRecognizerRepresentable {
    enum Phase {
        case changed
        case ended(velocity: CGFloat)
    }

    let action: (_ translation: CGFloat, _ phase: Phase) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = .left
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    /// Am Rand hat die Leiste Vorrang: Karussells und Filterleisten warten, bis klar ist, dass es keine Randgeste ist.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed:
            action(translation, .changed)
        case .ended:
            action(translation, .ended(velocity: recognizer.velocity(in: recognizer.view).x))
        case .cancelled, .failed:
            action(0, .ended(velocity: 0))
        default:
            break
        }
    }
}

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
