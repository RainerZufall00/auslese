import FeedCore
import Foundation
import Synchronization
import WebKit

/// Der Lesemodus schickt keine Cookies – außer für Websites, die der Nutzer freigegeben hat, nachdem er dort im
/// Browser der App selbst einer Cookie-Abfrage zugestimmt oder sich angemeldet hat. Die App stimmt nie selbst zu.
nonisolated final class ReaderCookies: ReaderCookieProvider {
    private let sites: Mutex<Set<String>>

    init(sites: Set<String>) {
        self.sites = Mutex(sites)
    }

    func update(_ sites: Set<String>) {
        self.sites.withLock { $0 = sites }
    }

    func cookieHeader(for url: URL) async -> String? {
        guard let host = url.host()?.lowercased(),
              sites.withLock({ sites in sites.contains { host == $0 || host.hasSuffix("." + $0) } })
        else { return nil }
        return await Self.header(for: url)
    }

    @MainActor private static func header(for url: URL) async -> String? {
        let host = url.host()?.lowercased() ?? ""
        let path = url.path().isEmpty ? "/" : url.path()
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { cookie in
            let domain = cookie.domain.lowercased().trimmingPrefix(".")
            return (host == domain || host.hasSuffix("." + domain))
                && path.hasPrefix(cookie.path)
                && (cookie.expiresDate ?? .distantFuture) > .now
                && (!cookie.isSecure || url.scheme == "https")
        }
        guard !cookies.isEmpty else { return nil }
        return HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
    }

    /// Die Website, für die eine Freigabe gilt: der Domainname ohne `www.` und Subdomains
    /// (`www.golem.de` → `golem.de`, `news.bbc.co.uk` → `bbc.co.uk`).
    static func site(of url: URL) -> String? {
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        let secondLevel = labels[labels.count - 2]
        let keep = labels.last!.count == 2 && ["co", "com", "org", "net", "gov", "ac"].contains(secondLevel) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }
}
