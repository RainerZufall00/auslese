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
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task {
            do {
                for try await item in model.database.observeArticle(id: articleID) {
                    let isFirst = self.item == nil
                    self.item = item
                    if isFirst, let item { await start(with: item) }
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
        let baseURL = item.article.url ?? item.source.siteURL ?? URL(string: "about:blank")!
        let siblings = await model.clusterSiblings(of: item.article)
        _ = page.load(html: ArticleHTML.render(item.article, source: item.source, siblings: siblings), baseURL: baseURL)
        self.page = page
        openedAt = .now
        openInteractionID = await model.didOpen(item.article)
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
