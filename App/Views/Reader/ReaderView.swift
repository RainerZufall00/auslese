import FeedCore
import Storage
import SwiftUI
import WebKit

struct ReaderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let articleID: Int64

    @State private var item: ArticleItem?
    @State private var page: WebPage?
    @State private var openedAt = Date.now
    @State private var openInteractionID: Int64?
    @State private var reachedEnd = false
    @State private var siblings: [ArticleItem] = []
    @State private var renderedKey: RenderKey?
    @State private var isLoadingFullText = false
    /// Hat die WebView den Inhalt schon einmal gezeigt? Bis dahin eine Ladeanzeige statt einer weißen Fläche.
    @State private var hasRendered = false
    /// Die WebView hat nicht rechtzeitig gerendert – dann zeigt der Reader den Text nativ.
    @State private var usesTextFallback = false
    @State private var renderGeneration = 0
    /// Laden und Beobachten laufen unabhängig von `.task`: In der zusammengeklappten Split-View bricht SwiftUI
    /// die Tasks des Readers beim Wechsel zum nächsten Artikel teils sofort ab, ohne sie neu zu starten –
    /// dann bliebe es bei der Ladeanzeige. Die Arbeit endet erst, wenn der Reader wirklich verschwindet.
    @State private var work = ReaderWork()
    @State private var summaryState = SummaryState.idle

    /// „Kurz gesagt“ während der Reader offen ist.
    private enum SummaryState: Equatable {
        case idle
        case streaming(String?)
        case done(String)
        case failed
    }

    /// Spätestens dann soll der Artikel lesbar sein, notfalls ohne WebView.
    private static let renderTimeout: Duration = .seconds(8)

    /// Was sich ändern kann, während der Reader offen ist – dann wird neu gerendert.
    private struct RenderKey: Equatable {
        var hasFullText: Bool
        var isPaywalled: Bool
    }

    var body: some View {
        Group {
            if usesTextFallback, let item {
                TextFallbackView(item: item)
            } else if let page {
                WebView(page)
                    .webViewOnScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.contentSize.height > 0
                            && geometry.visibleRect.maxY >= geometry.contentSize.height - 80
                    } action: { _, isAtEnd in
                        if isAtEnd { reachedEnd = true }
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .overlay {
                        if !hasRendered {
                            ProgressView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(.background)
                        }
                    }
            } else {
                ProgressView()
            }
        }
        .overlay(alignment: .bottom) {
            if isLoadingFullText {
                Label("Volltext wird geladen …", systemImage: "doc.text.magnifyingglass")
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect()
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isLoadingFullText)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .onAppear {
            work.startOnce {
                do {
                    for try await item in model.database.observeArticle(id: articleID) {
                        let isFirst = self.item == nil
                        self.item = item
                        guard let item else { continue }
                        if isFirst {
                            await start(with: item)
                        } else if renderKey(for: item) != renderedKey {
                            render(item)
                        }
                    }
                } catch {}
            }
        }
        .onDisappear {
            guard let article = item?.article else { return }
            let dwell = Date.now.timeIntervalSince(openedAt)
            let interactionID = openInteractionID
            let reachedEnd = reachedEnd
            Task { await model.didClose(article, openInteractionID: interactionID, dwell: dwell, reachedEnd: reachedEnd) }
        }
    }

    private func start(with item: ArticleItem) async {
        let openURL = openURL
        var configuration = WebPage.Configuration()
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        let page = WebPage(configuration: configuration, navigationDecider: ExternalLinkDecider(open: { openURL($0) }))
        self.page = page
        work.add {
            // WebKit beendet Web-Prozesse bei Speicherdruck oder im Hintergrund; danach bliebe die Ansicht leer.
            while !Task.isCancelled {
                do {
                    for try await _ in page.navigations {}
                    try? await Task.sleep(for: .seconds(1))
                } catch WebPage.NavigationError.webContentProcessTerminated {
                    if let item = self.item { render(item) }
                } catch {
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        siblings = await model.clusterSiblings(of: item.article)
        render(item)
        openedAt = .now
        openInteractionID = await model.didOpen(item.article)

        // Lesemodus nur bei Bedarf (kurzer Feed-Text, noch nicht versucht) – meist hat der Vorab-Download ihn schon.
        if item.article.fullTextFetchedAt == nil, item.article.wordCount < RefreshPipeline.teaserWordCount, item.article.url != nil {
            isLoadingFullText = true
            await model.loadFullTextIfNeeded(item.article)
            isLoadingFullText = false
        }

        // Erst danach zusammenfassen: Mit dem Volltext wird die Zusammenfassung besser.
        await summarize()
    }

    /// Streamt „Kurz gesagt“ in die bereits angezeigte Seite, ohne sie neu zu laden.
    private func summarize() async {
        guard summaryState == .idle, let item, let stream = model.streamSummary(for: item) else { return }
        summaryState = .streaming(nil)
        var latest: String?
        do {
            for try await partial in stream {
                latest = partial
                summaryState = .streaming(partial)
                _ = try? await page?.callJavaScript(ArticleHTML.updateSummaryScript, arguments: ["summary": partial], contentWorld: .defaultClient)
            }
            if let latest { summaryState = .done(latest) } else { throw CancellationError() }
        } catch {
            // Kein Fehlerhinweis: Dann gibt es eben nur den Artikel.
            summaryState = .failed
            _ = try? await page?.callJavaScript(ArticleHTML.removeSummaryScript, contentWorld: .defaultClient)
        }
    }

    private func summaryBlock(for item: ArticleItem) -> ArticleHTML.Summary {
        if let summary = item.article.summary { return .text(summary) }
        switch summaryState {
        case .streaming(let partial): return .pending(partial)
        case .done(let summary): return .text(summary)
        case .failed: return .none
        case .idle: return model.summaryInput(for: item) == nil ? .none : .pending(nil)
        }
    }

    private func renderKey(for item: ArticleItem) -> RenderKey {
        RenderKey(hasFullText: item.article.fullContent != nil, isPaywalled: item.article.isPaywalled)
    }

    private func render(_ item: ArticleItem) {
        guard let page else { return }
        let baseURL = item.article.url ?? item.source.siteURL ?? URL(string: "about:blank")!
        let events = page.load(html: ArticleHTML.render(item.article, source: item.source, siblings: siblings, summary: summaryBlock(for: item)), baseURL: baseURL)
        renderedKey = renderKey(for: item)
        renderGeneration += 1
        let generation = renderGeneration

        Task {
            do {
                for try await event in events where event == .committed || event == .finished {
                    hasRendered = true
                }
            } catch {
                if generation == renderGeneration, !hasRendered { usesTextFallback = true }
            }
        }
        Task {
            try? await Task.sleep(for: Self.renderTimeout)
            if generation == renderGeneration, !hasRendered { usesTextFallback = true }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let article = item?.article {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.toggleSaved(article) }
                } label: {
                    if article.isSaved {
                        Label("Nicht mehr merken", systemImage: "bookmark.fill")
                    } else {
                        Label("Merken", systemImage: "bookmark")
                    }
                }
                if let url = article.url {
                    ShareLink(item: url)
                        .simultaneousGesture(TapGesture().onEnded { model.didShare(article) })
                    Button("Original öffnen", systemImage: "globe") {
                        openURL(url)
                    }
                }
            }
        }
    }
}

/// Hält die Arbeit eines Readers am Leben, solange es ihn gibt (`@State` lebt so lange wie die Ansicht),
/// und bricht sie ab, wenn er verschwindet.
private final class ReaderWork {
    private var tasks: [Task<Void, Never>] = []
    private var started = false

    @MainActor
    func startOnce(_ operation: @escaping @MainActor () async -> Void) {
        guard !started else { return }
        started = true
        add(operation)
    }

    @MainActor
    func add(_ operation: @escaping @MainActor () async -> Void) {
        tasks.append(Task { @MainActor in await operation() })
    }

    deinit {
        tasks.forEach { $0.cancel() }
    }
}

/// Notfall-Darstellung ohne WebView: derselbe Artikel als schlichter Text.
private struct TextFallbackView: View {
    let item: ArticleItem

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.source.title.uppercased())
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
                Text(item.article.title)
                    .font(.title2.bold())
                Text(item.article.publishedAt, format: .dateTime.day().month(.wide).year().hour().minute())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(bodyText)
                    .font(.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding()
        }
    }

    private var bodyText: String {
        HTMLText.paragraphs(from: item.article.readableContent ?? item.article.excerpt ?? "").joined(separator: "\n\n")
    }
}

/// Der Reader lädt nur den eigenen HTML-Inhalt; angetippte Links öffnen sich im In-App-Browser.
private struct ExternalLinkDecider: WebPage.NavigationDeciding {
    let open: @MainActor (URL) -> Void

    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        preferences.allowsContentJavaScript = false
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        if url.scheme == "http" || url.scheme == "https" {
            open(url)
        }
        return .cancel
    }
}
