import Foundation

public struct HTTPResponse: Sendable {
    public var data: Data
    public var statusCode: Int
    /// URL nach Weiterleitungen.
    public var url: URL
    public var headers: [String: String]

    public init(data: Data, statusCode: Int, url: URL, headers: [String: String] = [:]) {
        self.data = data
        self.statusCode = statusCode
        self.url = url
        self.headers = headers
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(session: URLSession = URLSessionHTTPClient.makeSession()) {
        self.session = session
    }

    /// - Parameter respectsLowDataMode: Für Vorab-Downloads, die warten können – im Datensparmodus bleibt es aus.
    public static func makeSession(respectsLowDataMode: Bool = false) -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.allowsConstrainedNetworkAccess = !respectsLowDataMode
        // Conditional GET übernehmen wir selbst über ETag/Last-Modified.
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        // Ein Feedreader braucht keine Cookies – weniger Tracking, und Einwilligungsseiten (z. B. YouTube) bleiben aus.
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.httpAdditionalHeaders = ["User-Agent": "NextgenRSS/1.0 (iOS; +on-device RSS reader)"]
        return URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key] = value
            }
        }
        return HTTPResponse(data: data, statusCode: http.statusCode, url: http.url ?? request.url!, headers: headers)
    }
}
