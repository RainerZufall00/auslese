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
    /// Noch offen, ob die Seite einen Artikel enthält – bis dahin verdeckt eine Ladeanzeige das Original (`isCovered`).
    @State private var isAwaitingReader = true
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
                    .accessibilityHidden(reader != nil || isCovered)
                if let reader {
                    WebView(reader)
                        .task { await watch(reader) { self.reader = nil } }
                }
                if isCovered {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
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
            // Fertig geladen, ohne dass `watch` die neue Seite gemeldet hat (etwa ohne Netz): trotzdem entscheiden,
            // damit niemand hinter der Ladeanzeige hängen bleibt.
            if isLoading { automaticReader = nil } else if automaticReader == nil { openReaderAutomatically() }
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
            // Fußnoten und Sprungmarken führen ins Original, alles andere auf eine neue Seite.
            let isSamePage = link.absoluteString.prefix { $0 != "#" } == url.absoluteString.prefix { $0 != "#" }
            if isSamePage { self.reader = nil } else { leaveReader() }
            _ = page.load(URLRequest(url: link))
        }))
        let events = reader.load(html: ArticleHTML.render(webPage: url, title: title, contentHTML: content, design: design), baseURL: url)
        self.reader = reader
        // Erst fertig, wenn der Text da ist – so lange bleibt die Ladeanzeige davor.
        do {
            for try await event in events where event == .committed || event == .finished { break }
        } catch {}
    }

    /// Das Original bleibt verdeckt, bis der Lesemodus steht – sonst blitzt es bei jedem Artikel kurz auf.
    private var isCovered: Bool { isAwaitingReader && remembersReader && prefersReader }

    /// Vor dem Wechsel auf eine andere Seite.
    private func leaveReader() {
        automaticReader?.cancel()
        automaticReader = nil
        reader = nil
        isAwaitingReader = true
        // Manche Websites blättern, ohne neu zu laden – dann meldet die Seite nichts.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if isAwaitingReader, automaticReader == nil, !page.isLoading { openReaderAutomatically() }
        }
    }

    /// Bleibt der Lesemodus an, erscheint er bei jedem Artikel von selbst – sobald der Text da ist, ohne auf Bilder und
    /// Werbung zu warten. Startseiten und Cookie-Abfragen bleiben im Original. Ist das Original einmal zu sehen,
    /// schaltet nichts mehr von selbst um.
    private func openReaderAutomatically() {
        automaticReader?.cancel()
        guard remembersReader, prefersReader, reader == nil,
              currentURL.path().count > 1, !ArticleExtractor.isConsentPage(currentURL, requested: url)
        else {
            isAwaitingReader = false
            return
        }
        isAwaitingReader = true
        automaticReader = Task {
            let wait = """
                const deadline = Date.now() + limit * 1000;
                while (document.readyState !== 'complete' && document.readyState !== state && Date.now() < deadline) {
                    await new Promise(done => setTimeout(done, 50));
                }
                """
            // Zweiter Versuch, falls die Seite ihren Text erst nachlädt – aber nur kurz, sonst wartet man auf Übersichten.
            for (state, limit) in [("interactive", 8), ("complete", 2)] {
                _ = try? await page.callJavaScript(wait, arguments: ["state": state, "limit": limit], contentWorld: .defaultClient)
                guard !Task.isCancelled else { return }
                await showReader(isAutomatic: true)
                guard !Task.isCancelled else { return }
                if reader != nil { break }
            }
            isAwaitingReader = false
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
            Toggle("Lesemodus", systemImage: "doc.plaintext", isOn: Binding { reader != nil || isCovered } set: { isOn in
                automaticReader?.cancel()
                isAwaitingReader = false
                if isOn {
                    Task { await showReader() }
                } else {
                    prefersReader = false
                    reader = nil
                }
            })
            .disabled(!isCovered && (page.url == nil || isExtracting))
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Zurück", systemImage: "chevron.backward") {
                leaveReader()
                if let item = page.backForwardList.backList.last { _ = page.load(item) }
            }
            .disabled(page.backForwardList.backList.isEmpty)
            Button("Vor", systemImage: "chevron.forward") {
                leaveReader()
                if let item = page.backForwardList.forwardList.first { _ = page.load(item) }
            }
            .disabled(page.backForwardList.forwardList.isEmpty)
            Spacer()
            if page.isLoading {
                Button("Stopp", systemImage: "xmark") { page.stopLoading() }
            } else {
                Button("Neu laden", systemImage: "arrow.clockwise") {
                    leaveReader()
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
