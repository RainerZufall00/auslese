import FeedCore
import SwiftUI
import UIKit
import WebKit

extension View {
    /// Öffnet alle http(s)-Links dieser Ansicht und ihrer Kinder im In-App-Browser.
    /// Jede Präsentationsebene (Hauptfenster, Sheets) braucht einen eigenen Host,
    /// weil ein Sheet nur von der jeweils obersten Ebene aus präsentiert werden kann.
    func inAppBrowserHost() -> some View {
        modifier(InAppBrowserHost())
    }
}

private struct BrowserTarget: Identifiable {
    let id = UUID()
    let url: URL
}

private struct InAppBrowserHost: ViewModifier {
    @State private var target: BrowserTarget?

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "http" || url.scheme == "https" else { return .systemAction }
                target = BrowserTarget(url: url)
                return .handled
            })
            .sheet(item: $target) { target in
                InAppBrowser(url: target.url)
                    .presentationSizing(.page)
            }
    }
}

/// Ein schlichter Browser in der App. Er merkt sich Cookies wie ein normaler Browser –
/// einmal abgelehnte Cookie-Banner und Logins bleiben also erhalten (löschbar in den Einstellungen).
/// Mit einem Tipp geht es in den Standardbrowser des Systems.
struct InAppBrowser: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appDesign) private var design
    @State private var page: WebPage
    /// Die aufgeräumte Fassung der Seite, solange der Lesemodus an ist. Das Original bleibt darunter geladen.
    @State private var reader: WebPage?
    @State private var isExtracting = false
    @State private var foundNoArticle = false
    /// Zuletzt eingeschaltet? Dann öffnet der Browser auch die nächsten Artikel gleich im Lesemodus.
    @AppStorage("browserPrefersReader") private var prefersReader = false
    @State private var automaticReader: Task<Void, Never>?
    private let remembersReader: Bool
    private let url: URL
    private let pageReference: PageReference

    /// - Parameter remembersReader: `false`, wenn der Nutzer auf der Seite selbst zustimmen oder sich anmelden will –
    ///   der Lesemodus würde Cookie-Abfrage und Login sonst verdecken.
    init(url: URL, remembersReader: Bool = true) {
        self.url = url
        self.remembersReader = remembersReader
        let reference = PageReference()
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .default()
        let page = WebPage(configuration: configuration, navigationDecider: BrowserNavigationDecider(reference: reference))
        reference.page = page
        self.pageReference = reference
        _page = State(initialValue: page)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                WebView(page)
                    .accessibilityHidden(reader != nil)
                if let reader {
                    WebView(reader)
                        .task { await watch(reader) { self.reader = nil } }
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .top) {
                if page.isLoading {
                    ProgressView(value: page.estimatedProgress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .alert("Kein Artikeltext gefunden", isPresented: $foundNoArticle) {
                Button("OK") {}
            } message: {
                Text("Das passiert etwa bei Übersichten, Videos oder Bezahlartikeln ohne Abo.")
            }
        }
        .onAppear {
            if page.url == nil { _ = page.load(URLRequest(url: url)) }
        }
        .task {
            await watch(page, onCommit: openReaderAutomatically) { _ = page.load(URLRequest(url: currentURL)) }
        }
        .onChange(of: page.isLoading) { _, isLoading in
            // Zweiter Versuch, falls der Text erst mit dem Rest der Seite kam.
            if !isLoading { openReaderAutomatically() }
        }
        .onDisappear { automaticReader?.cancel() }
    }

    /// Wurde der Web-Prozess beendet (Speicherdruck, Hintergrund), die Seite neu laden statt leer zu bleiben –
    /// der Lesemodus kehrt dann zum Original zurück.
    private func watch(_ page: WebPage, onCommit: () -> Void = {}, onTermination: () -> Void) async {
        while !Task.isCancelled {
            do {
                for try await event in page.navigations where event == .committed { onCommit() }
                try? await Task.sleep(for: .seconds(1))
            } catch WebPage.NavigationError.webContentProcessTerminated {
                onTermination()
            } catch {
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Lesemodus für die Seite, wie sie gerade dasteht – also auch nach eigener Cookie-Zustimmung oder Anmeldung.
    /// - Parameter isAutomatic: Dann ohne Hinweis, wenn die Seite keinen Artikel enthält – sie bleibt einfach stehen.
    private func showReader(isAutomatic: Bool = false) async {
        isExtracting = true
        defer { isExtracting = false }
        let url = currentURL
        let script = "return [document.querySelector('meta[property=\"og:title\"]')?.content || document.title, document.documentElement.outerHTML];"
        let parts = try? await page.callJavaScript(script, contentWorld: .defaultClient) as? [String]
        var content: String?
        if let html = parts?.last {
            content = await Task.detached { try? ArticleExtractor.extract(html: html, url: url).contentHTML }.value
        }
        // Inzwischen weitergeblättert? Dann gehört der Text zur vorigen Seite.
        guard currentURL == url, !Task.isCancelled else { return }
        guard let title = parts?.first, let content else {
            foundNoArticle = !isAutomatic
            return
        }
        if !isAutomatic { prefersReader = true }
        var configuration = WebPage.Configuration()
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        let reader = WebPage(configuration: configuration, navigationDecider: ExternalLinkDecider(open: { link in
            self.reader = nil
            _ = page.load(URLRequest(url: link))
        }))
        _ = reader.load(html: ArticleHTML.render(webPage: url, title: title, contentHTML: content, design: design), baseURL: url)
        self.reader = reader
    }

    /// Bleibt der Lesemodus an, erscheint er bei jedem Artikel von selbst – sobald der Text da ist, ohne auf Bilder und
    /// Werbung zu warten. Startseiten und Cookie-Abfragen bleiben im Original.
    private func openReaderAutomatically() {
        automaticReader?.cancel()
        guard remembersReader, prefersReader, reader == nil else { return }
        automaticReader = Task {
            let waitForText = "while (document.readyState === 'loading') { await new Promise(done => document.addEventListener('readystatechange', done, { once: true })); }"
            _ = try? await page.callJavaScript(waitForText, contentWorld: .defaultClient)
            guard !Task.isCancelled, prefersReader, reader == nil,
                  currentURL.path().count > 1, !ArticleExtractor.isConsentPage(currentURL, requested: url)
            else { return }
            await showReader(isAutomatic: true)
        }
    }

    private var currentURL: URL { page.url ?? url }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Schließen", systemImage: "xmark", role: .close) { dismiss() }
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(page.title.isEmpty ? (currentURL.host() ?? "") : page.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 3) {
                    if currentURL.scheme == "https" {
                        Image(systemName: "lock.fill").imageScale(.small)
                    }
                    Text(currentURL.host() ?? "")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Toggle("Lesemodus", systemImage: "doc.plaintext", isOn: Binding { reader != nil } set: { isOn in
                if isOn {
                    Task { await showReader() }
                } else {
                    prefersReader = false
                    reader = nil
                }
            })
            .disabled(page.url == nil || isExtracting)
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Zurück", systemImage: "chevron.backward") {
                reader = nil
                if let item = page.backForwardList.backList.last { _ = page.load(item) }
            }
            .disabled(page.backForwardList.backList.isEmpty)
            Button("Vor", systemImage: "chevron.forward") {
                reader = nil
                if let item = page.backForwardList.forwardList.first { _ = page.load(item) }
            }
            .disabled(page.backForwardList.forwardList.isEmpty)
            Spacer()
            if page.isLoading {
                Button("Stopp", systemImage: "xmark") { page.stopLoading() }
            } else {
                Button("Neu laden", systemImage: "arrow.clockwise") {
                    reader = nil
                    _ = page.reload()
                }
            }
            ShareLink(item: currentURL)
            Button("Im Standardbrowser öffnen", systemImage: "safari") {
                UIApplication.shared.open(currentURL)
            }
        }
    }
}

/// Verweis auf die Seite für den Navigations-Entscheider (der beim Erzeugen der Seite schon existieren muss).
@MainActor
private final class PageReference {
    weak var page: WebPage?
}

private struct BrowserNavigationDecider: WebPage.NavigationDeciding {
    let reference: PageReference

    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .allow }
        // mailto:, tel:, App-Links … übernimmt das System – aber nur nach einem Tipp auf der Seite selbst. Von allein
        // oder aus einem eingebetteten Rahmen (Werbung) darf keine Seite eine andere App öffnen.
        if let scheme = url.scheme, !["http", "https", "about", "data", "blob"].contains(scheme) {
            if action.navigationType == .linkActivated, action.target?.isMainFrame ?? true {
                await UIApplication.shared.open(url)
            }
            return .cancel
        }
        // Links, die ein neues Fenster wollen (target="_blank"), im selben Browser öffnen.
        if action.target == nil {
            _ = reference.page?.load(action.request)
            return .cancel
        }
        return .allow
    }
}
