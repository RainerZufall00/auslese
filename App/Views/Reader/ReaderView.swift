import FeedCore
import Intelligence
import Storage
import SwiftUI
import WebKit

struct ReaderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(ModelProbe.self) private var probe
    @Environment(\.appDesign) private var design
    let articleID: Int64

    @State private var item: ArticleItem?
    @State private var page: WebPage?
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = ReadingClock()
    @State private var isVisible = false
    /// Schon als zu Ende gelesen vermerkt? Beim Tab-Wechsel verschwindet der Reader mehrmals.
    @State private var countedAsRead = false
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
    /// Enthält die zuletzt gerenderte Seite den „Kurz gesagt“-Block?
    @State private var renderedWithSummary = false
    @State private var summaryLogged = false
    /// Solange der Reader startet (inkl. Volltext), wird noch nicht über „Kurz gesagt“ entschieden.
    @State private var isPreparing = true
    /// Die Artikelseite im Browser der App, um dort selbst einer Cookie-Abfrage zuzustimmen.
    @State private var consentPage: ConsentPage?
    @State private var isConfirmingUnfollow = false
    /// Der Quelle wurde aus dem Reader heraus entfolgt – ihr Artikel ist weg.
    @State private var unfollowedSource: String?

    /// „Kurz gesagt“ während der Reader offen ist.
    private enum SummaryState: Equatable {
        case idle
        case streaming(String?)
        case done(String)
        /// Gescheitert – mit Hinweis und gegebenenfalls Knopf (siehe `ArticleHTML.Summary.failed`).
        case failed(ArticleHTML.Summary)
    }

    /// Spätestens dann soll der Artikel lesbar sein, notfalls ohne WebView.
    private static let renderTimeout: Duration = .seconds(8)

    /// Was sich ändern kann, während der Reader offen ist – dann wird neu gerendert.
    private struct RenderKey: Equatable {
        var hasFullText: Bool
        var triedFullText: Bool
        var isPaywalled: Bool
        var failure: FullTextFailure?
    }

    private struct ConsentPage: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        Group {
            if let unfollowedSource {
                ContentUnavailableView("\(unfollowedSource) entfolgt", systemImage: "checkmark.circle")
            } else if usesTextFallback, let item {
                TextFallbackView(item: item)
            } else if let page {
                WebView(page)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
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
        .sheet(item: $consentPage, onDismiss: retryAfterConsent) { page in
            InAppBrowser(url: page.url, remembersReader: false)
        }
        .confirmationDialog("\(item?.source.title ?? "") entfolgen?", isPresented: $isConfirmingUnfollow, titleVisibility: .visible) {
            Button("Entfolgen", role: .destructive) { unfollow() }
        } message: {
            Text("Die Artikel dieser Quelle werden entfernt. Gemerkte Artikel gehen dabei ebenfalls verloren.")
        }
        .onChange(of: scenePhase) { _, phase in
            clock.setRunning(isVisible && phase == .active)
        }
        .onAppear {
            isVisible = true
            clock.setRunning(scenePhase == .active)
            work.startOnce {
                do {
                    for try await item in model.database.observeArticle(id: articleID) {
                        let isFirst = self.item == nil
                        self.item = item
                        guard let item else { continue }
                        if isFirst {
                            // Nicht abwarten: Sonst kämen Änderungen (z. B. der frisch geladene Volltext)
                            // erst an, wenn die Entscheidung über „Kurz gesagt“ schon gefallen ist.
                            work.add { await start(with: item) }
                        } else if page != nil, renderKey(for: item) != renderedKey {
                            render(item)
                        }
                        summarizeIfReady()
                    }
                } catch {}
            }
        }
        .onDisappear {
            isVisible = false
            clock.setRunning(false)
            guard let article = item?.article else { return }
            let dwell = clock.elapsed()
            let interactionID = openInteractionID
            let reachedEnd = reachedEnd
            let isReadComplete = !countedAsRead
                && ReadingHeuristics.isReadComplete(dwellSeconds: dwell, wordCount: article.wordCount, reachedEnd: reachedEnd)
            if isReadComplete { countedAsRead = true }
            Task { await model.didClose(article, openInteractionID: interactionID, dwell: dwell, isReadComplete: isReadComplete) }
        }
    }

    private func start(with item: ArticleItem) async {
        let openURL = openURL
        var configuration = WebPage.Configuration()
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        let page = WebPage(configuration: configuration, navigationDecider: ExternalLinkDecider(
            open: { openURL($0) },
            summarize: { retrySummary() },
            consent: { if let url = self.item?.article.url { consentPage = ConsentPage(url: url) } },
            unfollow: { isConfirmingUnfollow = true }
        ))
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
        render(self.item ?? item)
        openInteractionID = await model.didOpen(item.article)

        // Lesemodus nur bei Bedarf (kurzer Feed-Text, noch nicht versucht) – meist hat der Vorab-Download ihn schon.
        await loadFullText()

        // Erst danach zusammenfassen: Mit dem Volltext wird die Zusammenfassung besser.
        isPreparing = false
        summarizeIfReady()
    }

    private func loadFullText() async {
        guard let article = item?.article, article.needsFullText else { return }
        isLoadingFullText = true
        await model.loadFullTextIfNeeded(article)
        isLoadingFullText = false
        // Den neuen Stand direkt holen – die Beobachtung meldet ihn erst einen Moment später.
        if let fresh = try? await model.database.article(id: articleID) {
            self.item = fresh
            if renderKey(for: fresh) != renderedKey { render(fresh) }
        }
    }

    private func unfollow() {
        guard let source = item?.source else { return }
        work.add {
            await model.unsubscribe(source)
            unfollowedSource = source.title
            dismiss()
        }
    }

    /// Nach dem Browser: Die Website ist für den Lesemodus freigegeben, der Volltext wird neu versucht.
    private func retryAfterConsent() {
        guard let url = item?.article.url else { return }
        work.add {
            await model.allowReaderCookies(for: url)
            if let fresh = try? await model.database.article(id: articleID) { item = fresh }
            await loadFullText()
        }
    }

    /// Startet „Kurz gesagt“, sobald der Artikel so weit ist – oder vermerkt einmal, warum nicht.
    private func summarizeIfReady() {
        guard summaryState == .idle, !isPreparing, page != nil, let item else { return }
        switch model.summaryCheck(for: item) {
        case .skipped(let reason):
            logSummary(item, reason)
            // Statt nichts: anbieten, der Quelle zu entfolgen (siehe `summaryBlock`).
            if !renderedWithSummary, model.lacksTextForSummary(item) { render(item) }
        case .ready:
            summaryState = .streaming(nil)
            if !renderedWithSummary { render(item) } // Platzhalter zeigen
            work.add { await summarize(item) }
        }
    }

    /// Ein Eintrag pro geöffnetem Artikel; ein Ergebnis (fertig oder Fehler) darf einen früheren Eintrag ersetzen.
    private func logSummary(_ item: ArticleItem, isResult: Bool = false, _ outcome: String) {
        guard !summaryLogged || isResult else { return }
        summaryLogged = true
        probe.logReader(source: item.source.title, title: item.article.title, outcome: outcome)
    }

    /// Knopf „Erneut versuchen“ bzw. „Zusammenfassung erstellen“ in „Kurz gesagt“.
    private func retrySummary() {
        guard let item, !isSummarizing else { return }
        summaryState = .streaming(nil)
        work.add {
            _ = try? await page?.callJavaScript(ArticleHTML.replaceSummaryScript,
                                                arguments: ["html": ArticleHTML.summaryBlock(.pending(nil))],
                                                contentWorld: .defaultClient)
            await summarize(item, retrying: true)
        }
    }

    private var isSummarizing: Bool {
        if case .streaming = summaryState { true } else { false }
    }

    /// Statt „Kurz gesagt“ einfach verschwinden zu lassen: kurzer Grund und, wo es Sinn hat, ein Knopf für einen neuen Versuch.
    private func showFailure(_ notice: ArticleHTML.Summary) async {
        summaryState = .failed(notice)
        _ = try? await page?.callJavaScript(ArticleHTML.replaceSummaryScript,
                                            arguments: ["html": ArticleHTML.summaryBlock(notice)],
                                            contentWorld: .defaultClient)
    }

    private static func failureNotice(for error: any Error) -> ArticleHTML.Summary {
        let failure = error as? SummaryFailure
        return .failed(
            message: failure?.notice ?? String(localized: "Die Zusammenfassung wurde abgebrochen."),
            button: failure?.isRetryable == false ? nil : String(localized: "Erneut versuchen")
        )
    }

    /// Streamt „Kurz gesagt“ in die bereits angezeigte Seite, ohne sie neu zu laden.
    private func summarize(_ item: ArticleItem, retrying: Bool = false) async {
        guard let stream = model.streamSummary(for: item, retrying: retrying) else {
            summaryState = .failed(.none)
            _ = try? await page?.callJavaScript(ArticleHTML.removeSummaryScript, contentWorld: .defaultClient)
            return
        }
        let clock = ContinuousClock()
        let start = clock.now
        var latest: String?
        do {
            for try await partial in stream {
                latest = partial
                summaryState = .streaming(partial)
                _ = try? await page?.callJavaScript(ArticleHTML.updateSummaryScript, arguments: ["summary": partial], contentWorld: .defaultClient)
            }
            guard let latest else { throw CancellationError() }
            summaryState = .done(latest)
            logSummary(item, isResult: true, String(localized: "Erstellt in \((clock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))"))
        } catch {
            // Der Reader schließt gerade – dann ist auch kein Hinweis mehr nötig.
            guard !Task.isCancelled else { return }
            await showFailure(Self.failureNotice(for: error))
            if !(error is CancellationError) {
                logSummary(item, isResult: true, "Fehler: " + ((error as? SummaryFailure)?.label ?? error.localizedDescription))
            }
        }
    }

    private func summaryBlock(for item: ArticleItem) -> ArticleHTML.Summary {
        if let summary = item.article.summary { return .text(summary) }
        switch summaryState {
        case .streaming(let partial): return .pending(partial)
        case .done(let summary): return .text(summary)
        case .failed(let notice): return notice
        case .idle:
            if model.summaryInput(for: item) != nil { return .pending(nil) }
            // Früher gescheitert (z. B. Schutzfilter): nicht von selbst wiederholen, aber anbieten.
            if model.canRetrySummary(for: item) {
                return .failed(message: String(localized: "Beim letzten Versuch ist keine Zusammenfassung entstanden."),
                               button: String(localized: "Zusammenfassung erstellen"))
            }
            if !isPreparing, model.lacksTextForSummary(item) {
                return .failed(message: String(localized: "Keine Zusammenfassung möglich: \(item.source.title) liefert hier zu wenig Text."),
                               button: String(localized: "\(item.source.title) entfolgen"),
                               action: ArticleHTML.unfollowURL)
            }
            return .none
        }
    }

    private func renderKey(for item: ArticleItem) -> RenderKey {
        RenderKey(
            hasFullText: item.article.fullContent != nil,
            triedFullText: item.article.fullTextFetchedAt != nil,
            isPaywalled: item.article.isPaywalled,
            failure: item.article.fullTextFailure
        )
    }

    private func render(_ item: ArticleItem) {
        guard let page else { return }
        let baseURL = item.article.url ?? item.source.siteURL ?? URL(string: "about:blank")!
        let summary = summaryBlock(for: item)
        renderedWithSummary = summary != .none
        if case .text = summary, !summaryLogged, item.article.summary != nil {
            logSummary(item, String(localized: "Gespeicherte Zusammenfassung"))
        }
        let events = page.load(html: ArticleHTML.render(item.article, source: item.source, siblings: siblings, summary: summary, design: design), baseURL: baseURL)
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

/// Der Reader lädt nur den eigenen HTML-Inhalt; angetippte Links öffnen sich im In-App-Browser. Formulare aus dem Feed
/// werden nie abgeschickt – sie könnten auf eine nachgemachte Anmeldeseite führen.
struct ExternalLinkDecider: WebPage.NavigationDeciding {
    let open: @MainActor (URL) -> Void
    /// Knopf in „Kurz gesagt“ (`ArticleHTML.summarizeURL`).
    var summarize: @MainActor () -> Void = {}
    /// „Im Browser zustimmen“ (`ArticleHTML.consentURL`).
    var consent: @MainActor () -> Void = {}
    /// „Quelle entfolgen“ (`ArticleHTML.unfollowURL`).
    var unfollow: @MainActor () -> Void = {}

    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        preferences.allowsContentJavaScript = false
        if action.navigationType == .formSubmitted || action.navigationType == .formResubmitted { return .cancel }
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        if url == ArticleHTML.summarizeURL {
            await summarize()
        } else if url == ArticleHTML.consentURL {
            await consent()
        } else if url == ArticleHTML.unfollowURL {
            await unfollow()
        } else if url.scheme == "http" || url.scheme == "https" {
            open(url)
        }
        return .cancel
    }
}
