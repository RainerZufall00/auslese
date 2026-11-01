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
    /// Lädt nur den Anfang der Antwort: bis `isEnough` zustimmt oder `limit` Bytes da sind.
    func sendPrefix(_ request: URLRequest, limit: Int, isEnough: @Sendable (Data) -> Bool) async throws -> HTTPResponse
}

extension HTTPClient {
    public func sendPrefix(_ request: URLRequest, limit: Int, isEnough: @Sendable (Data) -> Bool) async throws -> HTTPResponse {
        try await send(request)
    }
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
        configuration.httpAdditionalHeaders = ["User-Agent": "Auslese/1.0 (iOS; +on-device news reader)"]
        return URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        return try Self.httpResponse(data, response, request: request)
    }

    public func sendPrefix(_ request: URLRequest, limit: Int, isEnough: @Sendable (Data) -> Bool) async throws -> HTTPResponse {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        var data = Data()
        var lastCheck = 0
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit { break }
            if data.count - lastCheck >= 1024 {
                lastCheck = data.count
                if isEnough(data) { break }
            }
        }
        return try Self.httpResponse(data, response, request: request)
    }

    private static func httpResponse(_ data: Data, _ response: URLResponse, request: URLRequest) throws -> HTTPResponse {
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
