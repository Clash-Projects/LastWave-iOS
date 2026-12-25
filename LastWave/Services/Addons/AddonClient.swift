import Foundation

/// Speaks the addon HTTP protocol with one addon. Kept while the addon is installed, so prefetch and play
/// share its answers.
actor AddonClient {
    private let base: URL
    private let secret: String?
    private let fetch: ServiceFetch

    private let manifests = SharedRequests<AddonManifest>(lifetime: .seconds(600))
    private let searches = SharedRequests<[AddonTrack]>(lifetime: .seconds(600))
    /// Short, because stream addresses are signed and expire.
    private let streams = SharedRequests<AddonAnswer>(lifetime: .seconds(120))

    private var lastManifest: AddonManifest?
    private var manifestFailedAt: ContinuousClock.Instant?
    private var manifestDeadline: ContinuousClock.Instant?
    private var lastStatus: Int?
    private var missesInARow = 0
    private var restUntil: ContinuousClock.Instant?

    init(base: URL, secret: String?, fetch: @escaping ServiceFetch) {
        self.base = base
        self.secret = secret
        self.fetch = fetch
    }

    /// True for half a minute after three requests in a row got no answer at all.
    var isResting: Bool { restUntil.map { $0 > .now } ?? false }

    // MARK: Requests

    func manifest(fresh: Bool = false) async throws -> AddonManifest {
        try await manifests.value(for: "", fresh: fresh) { try await self.fetchManifest() }
    }

    func search(_ text: String, quality: AudioQuality, atmos: Bool, fresh: Bool = false) async throws -> [AddonTrack] {
        let query = Self.encode([("q", text)] + (await settings(quality, atmos: atmos)))
        return try await searches.value(for: query, fresh: fresh) {
            AddonTrack.list(from: try await self.send("/search", query: query))
        }
    }

    func stream(_ id: String, quality: AudioQuality, asDownload: Bool, fresh: Bool = false) async throws -> AddonAnswer {
        let query = Self.encode(await settings(quality, atmos: quality == .atmos))
        // Addons send ids as text for the path, sometimes already escaped.
        guard let id = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.union(CharacterSet(charactersIn: "%"))) else {
            throw LastWaveError.badResponse("The addon sent an unreadable answer.")
        }
        let headers = asDownload
            ? ["X-LW-Intent": "download", "User-Agent": "LastWave-Downloader/1.0"]
            : ["X-LW-Intent": "stream", "User-Agent": "LastWave-Player/1.0"]
        return try await streams.value(for: "\(id)?\(query)|\(asDownload)", fresh: fresh) {
            let json = try await self.send("/stream/\(id)", query: query, headers: headers)
            guard let answer = AddonAnswer(json) else { throw LastWaveError.notFound("The addon has no real file for this song.") }
            return answer
        }
    }

    func health() async -> AddonHealth {
        do {
            let manifest = try await self.manifest(fresh: true)
            let version = manifest.version.isEmpty ? nil : "v\(manifest.version)"
            let name = [manifest.name.isEmpty ? nil : manifest.name, version].compactMap { $0 }.joined(separator: " ")
            return .ok([lastStatus.map { "HTTP \($0)" }, name.isEmpty ? nil : name].compactMap { $0 }.joined(separator: " · "))
        } catch {
            if (try? await search("test", quality: .lossless, atmos: false, fresh: true)) != nil {
                return .ok("Search works, no manifest")
            }
            if case LastWaveError.http(let status) = error, [401, 403].contains(status) {
                return .failed("The addon refused this app or address (\(status)).")
            }
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Settings

    private func settings(_ quality: AudioQuality, atmos: Bool) async -> [(String, String)] {
        AddonManifest.query(for: quality, atmos: atmos, manifest: await manifestForRequest())
    }

    /// Waits at most two seconds in this client's life; later requests take the last known manifest while it loads.
    private func manifestForRequest() async -> AddonManifest? {
        if let manifestFailedAt, manifestFailedAt.duration(to: .now) < .seconds(60) { return lastManifest }
        let deadline = manifestDeadline ?? ContinuousClock.now + .seconds(2)
        manifestDeadline = deadline
        let left = ContinuousClock.now.duration(to: deadline)
        guard left > .zero else {
            Task { _ = try? await self.manifest() }
            return lastManifest
        }
        return (try? await ServiceHTTP.withDeadline(left) { try await self.manifest() }) ?? lastManifest
    }

    private func fetchManifest() async throws -> AddonManifest {
        do {
            let manifest = AddonManifest(try await send("/manifest.json"))
            lastManifest = manifest
            manifestFailedAt = nil
            return manifest
        } catch {
            manifestFailedAt = .now
            throw error
        }
    }

    // MARK: Transport

    private func send(_ path: String, query: String = "", headers: [String: String] = [:]) async throws -> AddonJSON {
        guard let url = URL(string: base.absoluteString + path + (query.isEmpty ? "" : "?" + query)) else {
            throw LastWaveError.badResponse("The addon address is not usable.")
        }
        var (data, response) = try await exchange(url, headers)
        if response.statusCode == 429 {
            try await Task.sleep(for: Self.busyWait(retryAfter: response.value(forHTTPHeaderField: "Retry-After")))
            (data, response) = try await exchange(url, headers)
        }
        lastStatus = response.statusCode
        guard (200..<300).contains(response.statusCode) else { throw LastWaveError.http(status: response.statusCode) }
        guard let json = try? JSONDecoder().decode(AddonJSON.self, from: data) else {
            throw LastWaveError.badResponse("The addon sent an unreadable answer.")
        }
        return json
    }

    private func exchange(_ url: URL, _ headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        for (name, value) in headers.merging(AddonSignature.headers(for: url, secret: secret), uniquingKeysWith: { $1 }) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        do {
            let answer = try await fetch(request)
            missesInARow = 0
            restUntil = nil
            return answer
        } catch let error as URLError where error.code != .cancelled {
            missesInARow += 1
            if missesInARow >= 3 { restUntil = ContinuousClock.now + .seconds(30) }
            throw error
        }
    }

    static func busyWait(retryAfter: String?) -> Duration {
        guard let seconds = retryAfter.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { return .seconds(1) }
        return .seconds(min(max(seconds, 0), 2))
    }

    private static func encode(_ query: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
        return query.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }
}
