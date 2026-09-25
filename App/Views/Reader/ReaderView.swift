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

    /// Was sich ändern kann, während der Reader offen ist – dann wird neu gerendert.
    private struct RenderKey: Equatable {
        var hasFullText: Bool
        var isPaywalled: Bool
    }

    var body: some View {
        Group {
            if let page {
                WebView(page)
                    .webViewOnScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.contentSize.height > 0
                            && geometry.visibleRect.maxY >= geometry.contentSize.height - 80
                    } action: { _, isAtEnd in
                        if isAtEnd { reachedEnd = true }
                    }
                    .ignoresSafeArea(edges: .bottom)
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
        .task {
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
        let page = WebPage(configuration: configuration, navigationDecider: ExternalLinkDecider(open: { openURL($0, prefersInApp: true) }))
        self.page = page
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
    }

    private func renderKey(for item: ArticleItem) -> RenderKey {
        RenderKey(hasFullText: item.article.fullContent != nil, isPaywalled: item.article.isPaywalled)
    }

    private func render(_ item: ArticleItem) {
        guard let page else { return }
        let baseURL = item.article.url ?? item.source.siteURL ?? URL(string: "about:blank")!
        _ = page.load(html: ArticleHTML.render(item.article, source: item.source, siblings: siblings), baseURL: baseURL)
        renderedKey = renderKey(for: item)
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
                    Button("Im Browser öffnen", systemImage: "safari") {
                        openURL(url, prefersInApp: true)
                    }
                }
            }
        }
    }
}

/// Der Reader lädt nur den eigenen HTML-Inhalt; angetippte Links öffnen sich im Browser.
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
