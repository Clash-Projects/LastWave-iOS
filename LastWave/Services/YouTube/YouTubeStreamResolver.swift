import Foundation

/// Finds a song's sound in a form that the app can play: Opus, AAC in MP4, HLS, or YouTube's SABR.
actor YouTubeStreamResolver: StreamResolving {
    static let probeReadBytes = 16 * 1024
    /// Some clients get addresses that serve one MiB and refuse the rest, so the test starts where that would show.
    private static let probeWindow = 1024 * 1024
    private static let cooldown: TimeInterval = 60
    private static let expiryMargin: TimeInterval = 120

    private struct Key: Hashable {
        var id: String
        var isSmall: Bool
    }

    private struct Found: Sendable {
        var stream: AudioStream
        var client: String
        var foundAt: Date
    }

    private let tube: InnerTube
    private let session: SessionBox?
    private let script: YouTubePlayerScript
    private let token: Token
    private let now: @Sendable () -> Date
    private var cache: [Key: Found] = [:]
    private var running: [Key: Task<Found, any Error>] = [:]
    /// Clients whose address for a video failed, and until when to skip them.
    private var cooling: [String: Date] = [:]
    /// How often in a row a client has let us down, whatever the song.
    private var failures: [String: Int] = [:]
    /// Clients that let us down three times, and until when they come last.
    private var resting: [String: Date] = [:]
    /// Songs whose Opus file failed to play.
    private var withoutOpus: Set<String> = []
    /// Replaces the visitor for the headset clients: YouTube refuses about one in seven there, always the same ones.
    private var spareVisitor: String?
    private var noNewVisitorUntil = Date.distantPast
    /// Whether the signed-in account gets Premium's files, and until when that is known.
    private var premium: (session: YouTubeSession, isOn: Bool, until: Date)?
    private var checkingPremium: Task<Void, Never>?

    /// Makes a proof-of-origin token for a video and a visitor, one that the check says yes to.
    typealias Token = @Sendable (_ video: String, _ visitor: String, _ isAccepted: @escaping @Sendable (String) async -> Bool) async -> String?

    init(
        tube: InnerTube = .shared, session: SessionBox? = nil, token: @escaping Token = { _, _, _ in nil },
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.tube = tube
        self.session = session
        self.token = token
        self.now = now
        script = YouTubePlayerScript(transport: tube.transport)
    }

    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
        guard Self.isVideoID(track.id) else { throw LastWaveError.unplayable("This song is not on YouTube.") }
        let key = Key(id: track.id, isSmall: quality == .low)
        if fresh {
            cooling = cooling.filter { $0.value > now() }
            for key in [Key(id: track.id, isSmall: true), Key(id: track.id, isSmall: false)] {
                if let failed = cache.removeValue(forKey: key) {
                    // The same client's AAC may well play.
                    if failed.stream.quality.codec != .opus || !withoutOpus.insert(track.id).inserted {
                        cooling["\(track.id)|\(failed.client)"] = now().addingTimeInterval(Self.cooldown)
                    }
                }
                running[key] = nil
            }
        } else if let found = cache[key], isFresh(found) {
            return found.stream
        }

        // Shared by callers and not cancelled with them: a prefetch dropped for a tap on the same song still pays off.
        let task: Task<Found, any Error> = if let current = running[key] { current } else { Task { try await resolve(key) } }
        running[key] = task
        defer { if running[key] == task { running[key] = nil } }
        let found = try await task.value
        cache = cache.filter { isFresh($0.value) }
        cache[key] = found
        return found.stream
    }

    private func isFresh(_ found: Found) -> Bool {
        let expiry = found.stream.expiresAt ?? found.foundAt
        return expiry.timeIntervalSince(now()) > Self.expiryMargin && now().timeIntervalSince(found.foundAt) < 4 * 3600
    }

    // MARK: Clients

    private func resolve(_ key: Key) async throws -> Found {
        do {
            return try await askClients(for: key)
        } catch let failure as LastWaveError {
            // Songs that were released again get a new ID, which YouTube Music can look up from the old one.
            guard let id = await replacement(for: key.id),
                  let found = try? await askClients(for: Key(id: id, isSmall: key.isSmall)) else { throw failure }
            return found
        }
    }

    private func askClients(for key: Key) async throws -> Found {
        let account = session?.current
        if !key.isSmall, let account, await hasPremium(account, sample: key.id), let found = try? await ask(Self.music, for: key, as: account) { return found }

        let rested = Self.clients.filter { (cooling["\(key.id)|\($0.id)"] ?? .distantPast) <= now() }
        let asked = rested.isEmpty ? Self.clients : rested
        resting = resting.filter { $0.value > now() }
        let ordered = asked.filter { resting[$0.id] == nil } + asked.filter { resting[$0.id] != nil }
        // Sequential clients on a slow or TLS-flaky line used to eat a
        // 30-second budget on the first two and never reach the rest,
        // which read as "no playable audio" for song after song.
        let deadline = now().addingTimeInterval(60)
        var reason: String?
        var networkFailed = false
        // A visitor YouTube has flagged fails the bot check for every
        // client that carries it, not just the headset ones. One fresh
        // visitor per song, then the same client is asked again with it.
        var freshVisitor: String?
        var visitorRefreshed = false
        for client in ordered where now() < deadline {
            while true {
                do {
                    if let found = try await ask(client, for: key, visitorOverride: freshVisitor) {
                        failures[client.id] = 0
                        return found
                    }
                    failed(client)
                    break
                } catch let refusal as Refusal {
                    if refusal.isFinal { throw LastWaveError.unplayable(refusal.reason) }
                    reason = reason ?? refusal.reason
                    if refusal.isBotCheck, !visitorRefreshed {
                        visitorRefreshed = true
                        await tube.forgetVisitor()
                        if let visitor = await tube.newVisitor() {
                            freshVisitor = visitor
                            continue
                        }
                    }
                    // The visitor is doubted, not this client: resting
                    // the client for it only shrinks the fallback pool.
                    if !refusal.isBotCheck { failed(client) }
                    break
                } catch is Transient {
                    // TLS, timeouts and 5xx say nothing about the
                    // client. Counting them rested innocent clients
                    // for ten minutes after three songs on a bad line.
                    networkFailed = true
                    break
                }
            }
        }
        // Songs for adults only play for someone who is signed in.
        if let account, let found = try? await ask(Self.music, for: key, as: account) { return found }
        if networkFailed, reason == nil {
            throw LastWaveError.unplayable("YouTube could not be reached. Check your connection and try again.")
        }
        throw LastWaveError.unplayable(reason ?? "YouTube has no playable audio for this song.")
    }

    private func failed(_ client: InnerTube.Client) {
        failures[client.id, default: 0] += 1
        guard failures[client.id] == 3 else { return }
        failures[client.id] = 0
        resting[client.id] = now().addingTimeInterval(600)
    }

    /// The network let us down, not YouTube and not the client.
    private struct Transient: Error {}

    /// YouTube's own word on why there is nothing to play.
    private struct Refusal: Error {
        var reason: String
        /// Holds for every client.
        var isFinal: Bool
        /// It doubts the visitor, not the song.
        var isBotCheck: Bool { reason.localizedCaseInsensitiveContains("bot") || reason.localizedCaseInsensitiveContains("reloaded") }
    }

    /// Nil when the client gave nothing that works.
    func ask(_ client: InnerTube.Client, for id: String, isSmall: Bool = false) async throws -> AudioStream? {
        try await ask(client, for: Key(id: id, isSmall: isSmall))?.stream
    }

    private func ask(
        _ client: InnerTube.Client, for key: Key, as account: YouTubeSession? = nil, visitorOverride: String? = nil
    ) async throws -> Found? {
        let player = await tube.player()
        guard client.name == "VISIONOS" else {
            return try await ask(client, for: key, as: account, visitor: visitorOverride ?? player.visitor, scriptPath: player.script)
        }

        var refusal: Refusal?
        do {
            if let found = try await ask(client, for: key, as: nil, visitor: visitorOverride ?? spareVisitor ?? player.visitor, scriptPath: nil) { return found }
        } catch let error as Refusal {
            guard error.isBotCheck else { throw error }
            refusal = error
        }
        for _ in 0..<2 where now() >= noNewVisitorUntil {
            guard let visitor = await tube.newVisitor() else { break }
            if let found = try? await ask(client, for: key, as: nil, visitor: visitor, scriptPath: nil) {
                spareVisitor = visitor
                return found
            }
        }
        // Then it's the song or the network.
        if now() >= noNewVisitorUntil { noNewVisitorUntil = now().addingTimeInterval(300) }
        if let refusal { throw refusal }
        return nil
    }

    private func ask(
        _ client: InnerTube.Client, for key: Key, as account: YouTubeSession?, visitor: String?, scriptPath: String?
    ) async throws -> Found? {
        var fields = Self.playerFields(key.id, client)
        if client.isWeb {
            guard let scriptPath, let timestamp = try? await script.timestamp(at: scriptPath) else { return nil }
            fields["playbackContext"] = ["contentPlaybackContext": ["signatureTimestamp": timestamp]]
        }
        let root: JSONNode
        do {
            root = JSONNode(try await tube.post("player", fields, as: client, session: account, visitor: visitor, attempts: 1, timeout: 8))
        } catch let error as URLError where error.code == .notConnectedToInternet {
            throw error
        } catch is URLError {
            throw Transient()
        } catch let error as LastWaveError {
            if case .http(let status) = error, status == 403 || status == 408 || status == 429 || status >= 500 {
                throw Transient()
            }
            return nil
        } catch {
            return nil
        }
        let candidates = Self.candidates(in: root, client: client, isSmall: key.isSmall, allowsOpus: !withoutOpus.contains(key.id), now: now())
        let sabr = Self.sabrPlan(in: root, client: client, isSmall: key.isSmall)
        if candidates.isEmpty, sabr == nil {
            guard let reason = root["playabilityStatus", "reason"].string else { return nil }
            throw Refusal(reason: reason, isFinal: Self.isGone(reason))
        }

        func found(_ stream: AudioStream) -> Found { Found(stream: stream, client: client.id, foundAt: now()) }
        var triedToken = false
        for candidate in candidates {
            guard client.isWeb, let scriptPath else {
                if let stream = await checked(candidate.stream, isSmall: key.isSmall) { return found(stream) }
                // Plain addresses are now stopped for want of a
                // proof-of-origin token on the non-web clients too.
                // One token per ask, tried on the first address that
                // the media host refuses.
                guard !triedToken, let visitor,
                      case .remote(let url, let headers) = candidate.stream.source else { continue }
                triedToken = true
                @Sendable func address(_ proof: String) -> URL { url.appending(queryItems: [URLQueryItem(name: "pot", value: proof)]) }
                guard let proof = await token(key.id, visitor, { await self.serves(address($0), headers: headers) }) else { continue }
                var stream = candidate.stream
                stream.source = .remote(address(proof), headers: headers)
                if let stream = await checked(stream, isSmall: key.isSmall) { return found(stream) }
                continue
            }
            var stream = candidate.stream
            guard case .remote(_, let headers) = stream.source,
                  let url = try? await script.open(url: candidate.url, cipher: candidate.cipher, at: scriptPath) else { continue }
            stream.source = .remote(url, headers: headers)
            if let stream = await checked(stream, isSmall: key.isSmall) { return found(stream) }
            // Only some songs need a token, and it takes seconds to make. An address that is merely slow doesn't.
            guard client.takesToken, let visitor, !(await serves(url, headers: headers)) else { continue }
            @Sendable func address(_ proof: String) -> URL { url.appending(queryItems: [URLQueryItem(name: "pot", value: proof)]) }
            guard let proof = await token(key.id, visitor, { await self.serves(address($0), headers: headers) }) else { continue }
            stream.source = .remote(address(proof), headers: headers)
            if let stream = await checked(stream, isSmall: key.isSmall) { return found(stream) }
        }

        guard var (plan, stream) = sabr else { return nil }
        if client.isWeb {
            guard let scriptPath, let url = try? await script.open(url: plan.url.absoluteString, cipher: nil, at: scriptPath) else { return nil }
            plan.url = url
        }
        if await !Self.serves(plan) {
            guard let visitor else { return nil }
            let shut = plan
            let proof = await token(key.id, visitor) { proof in
                var plan = shut
                plan.token = Self.decoded(proof)
                return await Self.serves(plan)
            }
            guard let proof else { return nil }
            plan.token = Self.decoded(proof)
        }
        stream.source = .sabr(plan)
        return found(stream)
    }

    /// Asks for the middle, because without the token it needs a song only begins.
    private static func serves(_ plan: SabrPlan) async -> Bool {
        let middle = plan.length / 2
        return (try? await RangeFetcher(plan).fetch(HybridRange(start: middle, end: middle + 1))) != nil
    }

    // MARK: Premium

    /// Answers at once: the first song doesn't wait for the check, the next one profits from it.
    private func hasPremium(_ account: YouTubeSession, sample id: String) async -> Bool {
        if let premium, premium.session == account, premium.until > now() { return premium.isOn }
        guard checkingPremium == nil else { return false }
        checkingPremium = Task {
            defer { checkingPremium = nil }
            let player = await tube.player()
            guard let path = player.script, let timestamp = try? await script.timestamp(at: path) else { return }
            var fields = Self.playerFields(id, Self.music)
            fields["playbackContext"] = ["contentPlaybackContext": ["signatureTimestamp": timestamp]]
            guard let data = try? await tube.post("player", fields, as: Self.music, session: account, attempts: 1, timeout: 10) else { return }
            let formats = JSONNode(data)["streamingData", "adaptiveFormats"].array
            guard !formats.isEmpty else { return }
            // The two 256 kbps files, AAC and Opus.
            let isOn = formats.contains { [141, 774].contains($0["itag"].int) }
            premium = (account, isOn, now().addingTimeInterval(6 * 3600))
        }
        return false
    }

    // MARK: Video

    /// Picture and sound together. HLS adapts to the connection; the plain file is a small one.
    func video(id: String) async throws -> MusicVideo {
        guard Self.isVideoID(id) else { throw LastWaveError.unplayable("This video is not on YouTube.") }
        var file: MusicVideo?
        var reason: String?
        for client in Self.clients where !client.isWeb {
            try Task.checkCancellation()
            guard let data = try? await tube.post("player", Self.playerFields(id, client), as: client, attempts: 1, timeout: 8) else { continue }
            let root = JSONNode(data)
            reason = reason ?? root["playabilityStatus", "reason"].string
            let streams = root["streamingData"]
            if let url = streams["hlsManifestUrl"].string.flatMap(URL.init(string:)), url.scheme == "https",
               let (_, response) = try? await tube.transport.data(Self.mediaRequest(url, headers: client.mediaHeaders)), response.statusCode == 200 {
                return MusicVideo(url: url, headers: client.mediaHeaders)
            }
            if file == nil, let url = streams["formats"].array.filter({ Self.isAAC($0, in: "video/mp4") }).lazy.compactMap(Self.address).first,
               await serves(url, headers: client.mediaHeaders) {
                file = MusicVideo(url: url, headers: client.mediaHeaders)
            }
        }
        if let file { return file }
        throw LastWaveError.unplayable(reason ?? "YouTube has no playable video for this song.")
    }

    private func replacement(for id: String) async -> String? {
        let fields: InnerTube.Fields = ["url": "https://music.youtube.com/watch?v=\(id)"]
        guard let data = try? await tube.post("navigation/resolve_url", fields, attempts: 1, timeout: 6),
              let other = JSONNode(data)["endpoint", "watchEndpoint", "videoId"].string,
              other != id, Self.isVideoID(other) else { return nil }
        return other
    }

    private static func isVideoID(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// Reasons that hold for every client, so asking the others is pointless.
    private static func isGone(_ reason: String) -> Bool {
        [
            "video has been removed", "video has been deleted", "video was removed", "video was deleted", "this video is private",
            "this is a private video", "not available in your country", "blocked in your country", "copyright claim",
        ].contains { reason.localizedCaseInsensitiveContains($0) }
    }

    private static func playerFields(_ id: String, _ client: InnerTube.Client) -> InnerTube.Fields {
        var fields: InnerTube.Fields = ["videoId": id, "contentCheckOk": true, "racyCheckOk": true]
        if !client.usesMusicHost { fields["videoCheckOk"] = true }
        return fields
    }

    /// YouTube Music's own web player, the only one that can carry an account.
    static let music = web("WEB_REMIX", "67", "1.20260707.12.00", userAgent: InnerTube.webUserAgent)

    private static func web(_ name: String, _ number: String, _ version: String, userAgent: String, usesMusicHost: Bool = true, takesToken: Bool = true) -> InnerTube.Client {
        InnerTube.Client(
            id: name, name: name, number: number, version: version, key: "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30", userAgent: userAgent,
            usesMusicHost: usesMusicHost, mediaHeaders: ["User-Agent": userAgent], isWeb: true, takesToken: takesToken
        )
    }

    /// Best first: plain addresses, then locked ones, then SABR, then the small file made for uploads from a phone.
    static let clients: [InnerTube.Client] = {
        let appleKey = "AIzaSyB-63vPrdThhKuerbB2N_l7Kwwcxj6yUAc"
        let kidsAgent = "com.google.android.apps.youtube.kids/7.36.1 (Linux; U; Android 11) gzip"
        let producerAgent = "com.google.ios.youtubeproducer/0.10 (iPhone16,2; U; CPU iOS 18_6_2 like Mac OS X;)"
        return [
            InnerTube.Client(
                id: "VISIONOS", name: "VISIONOS", number: "101", version: "0.1", key: appleKey,
                userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
                device: [
                    "osName": "VISION_OS", "osVersion": "1.3", "deviceMake": "Apple", "deviceModel": "RealityDevice14,1", "platform": "MOBILE",
                ]
            ),
            InnerTube.Client(
                id: "VISIONOS_1_02", name: "VISIONOS", number: "101", version: "1.02", key: appleKey,
                userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                device: ["osName": "visionOS", "osVersion": "26.5.23O471", "deviceMake": "Apple", "deviceModel": "RealityDevice17,1"]
            ),
            // The headset Android client: plain addresses, a different
            // refusal profile from the visionOS pair above.
            InnerTube.Client(
                id: "ANDROID_VR", name: "ANDROID_VR", number: "28", version: "1.65.10", key: appleKey,
                userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
                device: [
                    "osName": "Android", "osVersion": "12L", "androidSdkVersion": "32",
                    "deviceMake": "Oculus", "deviceModel": "Quest 3",
                ],
                usesMusicHost: false,
                mediaHeaders: ["User-Agent": "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"]
            ),
            // Has the songs for children, which the two above are refused.
            InnerTube.Client(
                id: "ANDROID_KIDS", name: "ANDROID_KIDS", number: "18", version: "7.36.1", key: "AIzaSyA8eiZmM1FaDVjRy-df2KTyQ_vz_yYM39w",
                userAgent: kidsAgent, device: ["osName": "Android", "osVersion": "11", "androidSdkVersion": "30", "userAgent": kidsAgent],
                usesMusicHost: false, mediaHeaders: ["User-Agent": kidsAgent]
            ),
            music,
            web(
                "TVHTML5_SIMPLY", "75", "1.0",
                userAgent: "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/25.lts.30.1034943-gold (unlike Gecko), Unknown_TV_Unknown_0/Unknown (Unknown, Unknown)",
                takesToken: false
            ),
            web(
                "MWEB", "2", "2.20261011.05.00",
                userAgent: "Mozilla/5.0 (iPad; CPU OS 16_7_10 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1,gzip(gfe)",
                usesMusicHost: false
            ),
            InnerTube.Client(
                id: "IOS", name: "IOS", number: "5", version: "20.03.02", key: appleKey,
                userAgent: "com.google.ios.youtube/20.03.02 (iPhone16,2; U; CPU iOS 18_2_1 like Mac OS X;)",
                device: [
                    "osName": "iPhone", "osVersion": "18.2.1.22C161", "deviceMake": "Apple", "deviceModel": "iPhone16,2",
                ],
                usesMusicHost: false,
                mediaHeaders: ["User-Agent": "com.google.ios.youtube/20.03.02 (iPhone16,2; U; CPU iOS 18_2_1 like Mac OS X;)"]
            ),
            InnerTube.Client(
                id: "IOS_PRODUCER", name: "IOS_PRODUCER", number: "92", version: "0.10", key: appleKey,
                userAgent: producerAgent,
                device: [
                    "osName": "iPhone", "osVersion": "18.6.2.22G100", "deviceMake": "Apple", "deviceModel": "iPhone16,2",
                    "userAgent": producerAgent,
                ],
                usesMusicHost: false, mediaHeaders: ["User-Agent": producerAgent, "Accept": "*/*"], isProgressive: true
            ),
        ]
    }()

    // MARK: Formats

    struct Candidate {
        var stream: AudioStream
        /// For the player script, when the address is locked.
        var url: String?
        var cipher: String?
    }

    /// Playable streams in the order to try them. `isSmall` asks for the lowest bitrate instead of the highest.
    static func candidates(in root: JSONNode, client: InnerTube.Client, isSmall: Bool, allowsOpus: Bool = true, now: Date) -> [Candidate] {
        let data = root["streamingData"]
        let answerExpiry = data["expiresInSeconds"].double.map { now.addingTimeInterval($0) }

        let formats = data["adaptiveFormats"].array.filter { isAAC($0, in: "audio/mp4") || (allowsOpus && !isSmall && isShortOpus($0)) }
            + (client.isProgressive ? data["formats"].array.filter { isAAC($0, in: "video/mp4") } : [])
        let ranked = formats
            .filter { address($0) != nil || (client.isWeb && $0["signatureCipher"].exists) }
            .sorted { left, right in
                // Dubs and the "stable volume" version share an itag with the real master.
                let (first, second) = (detour(left), detour(right))
                if first != second { return first < second }
                return isSmall ? worth(left) < worth(right) : worth(left) > worth(right)
            }

        var streams = ranked.prefix(4).map { format in
            let isVideo = format["mimeType"].string?.hasPrefix("video/") ?? false
            let url = address(format)
            return Candidate(
                stream: AudioStream(
                    source: .remote(url ?? URL(filePath: "/"), headers: client.mediaHeaders),
                    quality: quality(of: format, hidesBitrate: isVideo),
                    provider: "YouTube Music",
                    expiresAt: url.map { expiry(of: $0, answer: answerExpiry, now: now) } ?? answerExpiry,
                    gain: attenuation(format["loudnessDb"].double),
                    duration: format["approxDurationMs"].double.map { $0 / 1000 }
                ),
                url: url?.absoluteString, cipher: format["signatureCipher"].string
            )
        }
        if !client.isWeb, let url = data["hlsManifestUrl"].string.flatMap(URL.init(string:)), url.scheme == "https" {
            streams.append(Candidate(stream: AudioStream(
                source: .hls(url, headers: client.mediaHeaders),
                quality: StreamQuality(codec: .aac),
                provider: "YouTube Music",
                expiresAt: expiry(of: url, answer: answerExpiry, now: now),
                gain: attenuation(data["adaptiveFormats"].array.lazy.compactMap { $0["loudnessDb"].double }.first)
            )))
        }
        return streams
    }

    /// The sound over SABR, when the answer has what that takes.
    static func sabrPlan(in root: JSONNode, client: InnerTube.Client, isSmall: Bool) -> (SabrPlan, AudioStream)? {
        let formats = root["streamingData", "adaptiveFormats"].array
        func identity(_ format: JSONNode) -> SabrPlan.Format? {
            guard let itag = format["itag"].int, let modified = format["lastModified"].int, modified > 0 else { return nil }
            return .init(itag: itag, modified: modified, tags: format["xtags"].string)
        }
        // Always AAC: Opus has to be here whole before it plays.
        let sound = formats.filter { isAAC($0, in: "audio/mp4") && identity($0) != nil }
            .min { (detour($0), isSmall ? worth($0) : -worth($0)) < (detour($1), isSmall ? worth($1) : -worth($1)) }
        let picture = formats.filter { $0["height"].int != nil && identity($0) != nil }.min { ($0["height"].int ?? 0) < ($1["height"].int ?? 0) }
        guard let sound, let picture, let audio = identity(sound), let video = identity(picture), let number = Int(client.number),
              let url = root["streamingData", "serverAbrStreamingUrl"].string.flatMap(URL.init(string:)), SabrSession.isAllowed(url),
              let configuration = root["playerConfig", "mediaCommonConfig", "mediaUstreamerRequestConfig", "videoPlaybackUstreamerConfig"].string.flatMap(decoded),
              let length = sound["contentLength"].int, length > 0 else { return nil }
        let plan = SabrPlan(
            videoID: root["videoDetails", "videoId"].string ?? "", url: url, configuration: configuration, clientNumber: number,
            clientVersion: client.version, userAgent: client.userAgent, origin: client.isWeb ? (client.usesMusicHost ? client.origin : "https://m.youtube.com") : nil,
            audio: audio, audioTrack: sound["audioTrack", "id"].string, video: video, videoHeight: picture["height"].int ?? 144, length: Int64(length)
        )
        return (plan, AudioStream(
            source: .sabr(plan), quality: quality(of: sound), provider: "YouTube Music", expiresAt: query("expire", of: url).flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:)),
            gain: attenuation(sound["loudnessDb"].double), duration: sound["approxDurationMs"].double.map { $0 / 1000 }
        ))
    }

    private static func quality(of format: JSONNode, hidesBitrate: Bool = false) -> StreamQuality {
        StreamQuality(
            codec: isOpus(format) ? .opus : .aac, sampleRate: format["audioSampleRate"].double,
            bitrate: hidesBitrate ? nil : format["averageBitrate"].int ?? format["bitrate"].int
        )
    }

    /// Opus sounds as good as AAC of a higher bitrate.
    private static func worth(_ format: JSONNode) -> Int { (format["bitrate"].int ?? 0) * (isOpus(format) ? 13 : 10) }

    private static func isOpus(_ format: JSONNode) -> Bool { format["mimeType"].string.map { $0.hasPrefix("audio/webm") && $0.contains("opus") } ?? false }

    private static func isShortOpus(_ format: JSONNode) -> Bool {
        isOpus(format) && (1...OpusInMP4.largest).contains(Int64(format["contentLength"].int ?? 0))
    }

    private static func decoded(_ text: String) -> Data? {
        let plain = text.replacing("-", with: "+").replacing("_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }

    private static func isAAC(_ format: JSONNode, in container: String) -> Bool {
        guard let type = format["mimeType"].string else { return false }
        return type.hasPrefix(container) && type.contains("mp4a")
    }

    private static func address(_ format: JSONNode) -> URL? {
        guard let url = format["url"].string.flatMap(URL.init(string:)), url.scheme == "https" else { return nil }
        return url
    }

    private static func detour(_ format: JSONNode) -> Int {
        let audioTrack = format["audioTrack"]
        let isDub = audioTrack.exists && !audioTrack["audioIsDefault"].bool
        let isLevelled = format["isDrc"].bool || address(format).flatMap { query("xtags", of: $0) }?.contains("drc=1") == true
        return (isDub ? 2 : 0) + (isLevelled ? 1 : 0)
    }

    /// YouTube reports how far a song is above its -14 LUFS target. Like YouTube, only turn loud songs down.
    private static func attenuation(_ loudness: Double?) -> Double? { loudness.map { min(0, -$0) } }

    private static func expiry(of url: URL, answer: Date?, now: Date) -> Date {
        let own = query("expire", of: url).flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
        return [own, answer].compactMap(\.self).min() ?? now.addingTimeInterval(300)
    }

    private static func query(_ name: String, of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    // MARK: Checks

    /// The stream, once the media host has shown that it serves it.
    private func checked(_ stream: AudioStream, isSmall: Bool) async -> AudioStream? {
        guard let expiresAt = stream.expiresAt, expiresAt.timeIntervalSince(now()) > 30 else { return nil }
        switch stream.source {
        case .remote(let url, let headers) where stream.quality.codec == .opus:
            return await servesQuickly(url, headers: headers) ? stream : nil
        case .remote(let url, let headers):
            return await serves(url, headers: headers) ? stream : nil
        case .hls(let url, let headers):
            guard let audio = await audioPlaylist(in: url, headers: headers, isSmall: isSmall) else { return nil }
            var stream = stream
            stream.source = .hls(audio, headers: headers)
            return stream
        case .file, .hybrid, .sabr, .dash:
            return nil
        }
    }

    private func serves(_ url: URL, headers: [String: String]) async -> Bool {
        let length = Self.query("clen", of: url).flatMap(Int.init)
        let start = length.map { $0 > Self.probeWindow + Self.probeReadBytes ? Self.probeWindow : 0 } ?? 0
        let end = min(start + Self.probeWindow, length ?? .max) - 1
        var request = Self.mediaRequest(url, headers: headers)
        // Ask for the whole window: the host lets short reads through where it refuses playback.
        request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        guard let response = try? await tube.transport.probe(request) else { return false }
        let type = response.mimeType ?? ""
        return [200, 206].contains(response.statusCode) && !["text/html", "text/plain", "application/json"].contains(type)
    }

    /// Opus only plays once all of it is here, so it is worth it only on a line that brings it in within a second or two.
    private func servesQuickly(_ url: URL, headers: [String: String]) async -> Bool {
        guard let length = Self.query("clen", of: url).flatMap(Int.init), length > 0 else { return false }
        let sample = 256 * 1024
        let start = length > Self.probeWindow + sample ? Self.probeWindow : 0
        var request = Self.mediaRequest(url, headers: headers)
        request.setValue("bytes=\(start)-\(min(start + sample, length) - 1)", forHTTPHeaderField: "Range")
        let clock = ContinuousClock(), begin = clock.now
        guard let (data, response) = try? await tube.transport.data(request), response.statusCode == 206, !data.isEmpty else { return false }
        // One part after another, which is the worst case: the player loads several at once.
        return (clock.now - begin) * (Double(length) / Double(data.count)) < .seconds(3)
    }

    /// The sound-only playlist inside a video's HLS manifest, so no data goes to pictures.
    private func audioPlaylist(in manifest: URL, headers: [String: String], isSmall: Bool) async -> URL? {
        guard let (data, response) = try? await tube.transport.data(Self.mediaRequest(manifest, headers: headers)),
              response.statusCode == 200 else { return nil }
        return Self.audioPlaylist(in: String(decoding: data, as: UTF8.self), isSmall: isSmall) ?? manifest
    }

    static func audioPlaylist(in manifest: String, isSmall: Bool) -> URL? {
        let lines = manifest.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }
        // Dubs sit in the same groups as the original.
        let originals = lines.filter { $0.contains("DEFAULT=YES") }
        let playlists = (originals.isEmpty ? lines : originals)
            .compactMap { line -> (group: Int, url: URL)? in
                guard let group = line.firstMatch(of: /GROUP-ID="(\d+)"/)?.1, let number = Int(group),
                      let address = line.firstMatch(of: /URI="([^"]+)"/)?.1, let url = URL(string: String(address)) else { return nil }
                return (number, url)
            }
            .sorted { $0.group < $1.group }
        // 233 is the small one, 234 the good one.
        return (isSmall ? playlists.first : playlists.last)?.url
    }

    private static func mediaRequest(_ url: URL, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }
}
