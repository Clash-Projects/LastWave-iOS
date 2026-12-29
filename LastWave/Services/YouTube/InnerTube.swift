import Foundation

struct HTTPTransport: Sendable {
    var data: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Reads only the first bytes, so a body that stalls right after its headers counts as a failure.
    var probe: @Sendable (URLRequest) async throws -> HTTPURLResponse
    /// Drops pooled connections. A TLS handshake that failed once can
    /// poison the pool, so retries after one start on a fresh session.
    var reset: @Sendable () -> Void = {}

    static let live: HTTPTransport = {
        @Sendable func makeSession() -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            // Requests carry their own consent cookie; stored ones would replace it.
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            // Fail a stalled handshake fast enough for the retry to matter.
            configuration.timeoutIntervalForRequest = 20
            configuration.waitsForConnectivity = false
            return URLSession(configuration: configuration)
        }
        let box = SessionBox(session: makeSession())
        return HTTPTransport(
            data: { request in
                let (data, response) = try await box.session.data(for: request)
                return (data, try HTTPTransport.httpResponse(response))
            },
            probe: { request in
                let (bytes, response) = try await box.session.bytes(for: request)
                defer { bytes.task.cancel() }
                var count = 0
                for try await _ in bytes {
                    count += 1
                    if count == YouTubeStreamResolver.probeReadBytes { break }
                }
                guard count > 0 else { throw URLError(.zeroByteResource) }
                return try HTTPTransport.httpResponse(response)
            },
            reset: { box.replace(with: makeSession()) }
        )
    }()

    /// The live session, swappable after a TLS failure.
    private final class SessionBox: @unchecked Sendable {
        private let lock = NSLock()
        private var current: URLSession
        init(session: URLSession) { current = session }
        var session: URLSession { lock.withLock { current } }
        func replace(with session: URLSession) {
            let old = lock.withLock { let old = current; current = session; return old }
            old.invalidateAndCancel()
        }
    }

    private static func httpResponse(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return response
    }
}

/// YouTube's private API. Signed out unless a call brings a session. Holds the visitor session that the catalogue and the player share.
actor InnerTube {
    static let shared = InnerTube()

    typealias Fields = [String: any Sendable]

    struct Client: Sendable {
        var id: String
        var name: String
        var number: String
        var version: String
        var key: String
        var userAgent: String
        var device: [String: String] = [:]
        var usesMusicHost = true
        var mediaHeaders: [String: String] = [:]
        /// Only offers audio inside a video file.
        var isProgressive = false
        /// Runs YouTube's player script: its addresses are locked.
        var isWeb = false
        /// A proof-of-origin token opens the songs that its addresses otherwise stop after a minute.
        var takesToken = false

        var origin: String { usesMusicHost ? "https://music.youtube.com" : "https://www.youtube.com" }

        static func webMusic(version: String, key: String) -> Client {
            Client(id: "WEB_REMIX", name: "WEB_REMIX", number: "67", version: version, key: key, userAgent: InnerTube.webUserAgent)
        }
    }

    private struct Config {
        var key = "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30"
        var version = "1.20260707.12.00"
        var visitorData: String?
        /// Where YouTube's player script is.
        var script: String?
    }

    nonisolated let transport: HTTPTransport
    private var config: Config?
    private var loading: Task<Config, Never>?
    private var lastLoad = Date.distantPast

    static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
    /// Answers the EU consent page, which otherwise replaces every response.
    private static let consentCookie = "CONSENT=YES+cb.20210328-17-p0.en+FX+100; SOCS=CAISEwgDEgk0ODE3Nzk3MjQaAmVuIAEaBgiA_LyaBg"

    init(transport: HTTPTransport = .live) { self.transport = transport }

    /// Posts as `client`, or as YouTube Music on the web when nil. A `visitor` of the caller's own is kept whatever happens.
    /// `namesDays` is for pages with titles like "Today": they come in English and by this device's clock.
    func post(
        _ endpoint: String, _ fields: Fields, as client: Client? = nil, session: YouTubeSession? = nil, visitor: String? = nil,
        namesDays: Bool = false, attempts: Int = 2, timeout: TimeInterval = 15
    ) async throws -> Data {
        var config = await currentConfig()
        if let visitor { config.visitorData = visitor }
        let client = client ?? .webMusic(version: config.version, key: config.key)
        var clean = false
        var failures = 0
        while true {
            do {
                let request = try makeRequest(
                    endpoint, fields, client, session: session, visitorData: clean ? visitor : config.visitorData, clean: clean, namesDays: namesDays, timeout: timeout
                )
                let (data, response) = try await transport.data(request)
                switch response.statusCode {
                case 200..<300:
                    // A visitor that belongs to an account must not leak into signed-out calls.
                    if session == nil, visitor == nil { remember(data, afterCleanRetry: clean, sent: config.visitorData) }
                    return data
                case 400 where !clean:
                    // Nearly always the device's language or a stale visitor: resend once without them.
                    clean = true
                case let status:
                    throw LastWaveError.http(status: status)
                }
            } catch {
                failures += 1
                // A TLS handshake failure is nearly always the network
                // (carrier, VPN, captive portal), not the host: its
                // certificate is fine. It earns extra tries on a fresh
                // session with real backoff, where 250ms on the same
                // pooled connection just failed the same way again.
                let tls = Self.isTLSFailure(error)
                let limit = tls ? max(attempts, 4) : attempts
                guard failures < limit, !Task.isCancelled, Self.isTransient(error) else { throw error }
                if tls { transport.reset() }
                try await Task.sleep(for: .milliseconds(tls ? [500, 1_200, 2_500][min(failures - 1, 2)] : 350 * failures))
            }
        }
    }

    /// Drops the visitor session so that the next call starts a new one.
    func forgetVisitor() {
        config = nil
        lastLoad = .distantPast
    }

    /// The current visitor, and where the player script that goes with it is.
    func player() async -> (visitor: String?, script: String?) {
        let config = await currentConfig()
        return (config.visitorData, config.script)
    }

    /// Someone YouTube has not seen before. Leaves the current visitor alone.
    func newVisitor() async -> String? {
        let config = config ?? Config()
        let client = Client.webMusic(version: config.version, key: config.key)
        guard let request = try? makeRequest("visitor_id", [:], client, visitorData: nil, clean: true, timeout: 6),
              let (data, response) = try? await transport.data(request), response.statusCode == 200 else { return nil }
        return Self.visitor(JSONNode(data)["responseContext", "visitorData"].string)
    }

    private func remember(_ data: Data, afterCleanRetry clean: Bool, sent: String?) {
        if clean, let sent, config?.visitorData == sent { config?.visitorData = nil }
        guard config != nil, config?.visitorData == nil else { return }
        config?.visitorData = Self.visitor(JSONNode(data)["responseContext", "visitorData"].string)
    }

    static func isTLSFailure(_ error: any Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        return [
            .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
            .clientCertificateRejected, .clientCertificateRequired,
        ].contains(urlError.code)
    }

    private static func isTransient(_ error: any Error) -> Bool {
        if case LastWaveError.http(let status) = error { return [403, 408, 429].contains(status) || status >= 500 }
        return error is URLError
    }

    // MARK: Requests

    private func makeRequest(
        _ endpoint: String, _ fields: Fields, _ client: Client, session: YouTubeSession? = nil,
        visitorData: String?, clean: Bool, namesDays: Bool = false, timeout: TimeInterval
    ) throws -> URLRequest {
        guard let url = URL(string: "\(client.origin)/youtubei/v1/\(endpoint)?key=\(client.key)&prettyPrint=false") else {
            throw URLError(.badURL)
        }
        let (deviceLanguage, region) = clean ? ("en", "US") : Self.languageAndRegion(for: .current)
        var context: [String: String] = client.device
        let language = namesDays ? "en" : deviceLanguage
        if namesDays, !clean {
            context["timeZone"] = TimeZone.current.identifier
            context["utcOffsetMinutes"] = String(TimeZone.current.secondsFromGMT() / 60)
        }
        context["clientName"] = client.name
        context["clientVersion"] = client.version
        context["hl"] = language
        context["gl"] = region
        context["visitorData"] = visitorData
        var body = fields
        body["context"] = ["client": context]

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        for (name, value) in [
            "Content-Type": "application/json",
            "User-Agent": client.userAgent,
            "Origin": client.origin,
            "X-Origin": client.origin,
            "Referer": client.origin + "/",
            "X-Goog-Api-Format-Version": "1",
            "X-YouTube-Client-Name": client.number,
            "X-YouTube-Client-Version": client.version,
            "Accept-Language": "\(language)-\(region),\(language);q=0.9,en;q=0.8",
            "Cookie": Self.consentCookie,
        ] { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        for (name, value) in session?.headers(origin: client.origin) ?? [:] {
            request.setValue(name == "Cookie" ? "\(Self.consentCookie); \(value)" : value, forHTTPHeaderField: name)
        }
        return request
    }

    /// A page of the site itself, as the signed-in browser would load it.
    func page(_ path: String, session: YouTubeSession) async throws -> Data {
        guard let url = URL(string: "https://music.youtube.com/\(path)") else { throw URLError(.badURL) }
        let (data, status) = try await visit(url, session: session)
        guard status == 200 else { throw LastWaveError.http(status: status) }
        return data
    }

    /// Sends the login along: only for YouTube's own addresses.
    func visit(_ url: URL, session: YouTubeSession) async throws -> (data: Data, status: Int) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        for (name, value) in session.headers(origin: "https://music.youtube.com") { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await transport.data(request)
        return (data, response.statusCode)
    }

    /// InnerTube refuses language and region codes it does not know.
    static func languageAndRegion(for locale: Locale) -> (String, String) {
        let code = locale.region?.identifier ?? "US"
        let isUsable = code.count == 2 && code.allSatisfy { $0.isASCII && $0.isUppercase }
            && !["CN", "RU", "IR", "KP", "CU", "SY", "BY", "XA", "XB", "XC", "XK", "ZZ"].contains(code)
        let language = switch locale.language.languageCode?.identifier ?? "en" {
        case "zh" where code == "HK": "zh-HK"
        case "zh" where code == "TW" || locale.language.script == .hanTraditional: "zh-TW"
        case "zh": "zh-CN"
        case "pt" where code == "PT": "pt-PT"
        case let other: other
        }
        return (language, isUsable ? code : "US")
    }

    // MARK: Visitor session

    private func currentConfig() async -> Config {
        if let config, config.visitorData != nil || Date.now.timeIntervalSince(lastLoad) < 30 { return config }
        if let loading { return await loading.value }
        let task = Task { await loadConfig() }
        loading = task
        let loaded = await task.value
        loading = nil
        lastLoad = .now
        config = loaded
        return loaded
    }

    private func loadConfig() async -> Config {
        var config = Config()
        if let url = URL(string: "https://music.youtube.com/") {
            var request = URLRequest(url: url, timeoutInterval: 6)
            request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")
            if let (page, response) = try? await transport.data(request), response.statusCode == 200 {
                config.key = Self.setting("INNERTUBE_API_KEY", in: page) ?? config.key
                config.version = Self.setting("INNERTUBE_CONTEXT_CLIENT_VERSION", in: page) ?? config.version
                config.visitorData = Self.visitor(Self.setting("VISITOR_DATA", in: page) ?? Self.setting("EOM_VISITOR_DATA", in: page))
                config.script = Self.setting("jsUrl", in: page) ?? Self.setting("PLAYER_JS_URL", in: page)
            }
        }
        if config.visitorData == nil { config.visitorData = await newVisitor() }
        return config
    }

    /// The value of `"name":"value"` in the web player's page.
    private static func setting(_ name: String, in page: Data) -> String? {
        guard let start = page.range(of: Data("\"\(name)\":\"".utf8))?.upperBound,
              let end = page[start...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        return String(decoding: page[start..<end], as: UTF8.self)
            .replacing("\\u003d", with: "=").replacing("\\x3d", with: "=").replacing("\\/", with: "/")
    }

    private static func visitor(_ token: String?) -> String? {
        guard let token, token.count >= 15,
              token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+/=-_%~".contains($0)) }) else { return nil }
        return token
    }
}
