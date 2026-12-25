import Foundation

/// Finds an audio address that `AVPlayer` can decode: AAC in MP4, or HLS.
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
    private let now: @Sendable () -> Date
    private var cache: [Key: Found] = [:]
    private var running: [Key: Task<Found, any Error>] = [:]
    /// Clients whose address for a video failed, and until when to skip them.
    private var cooling: [String: Date] = [:]

    init(tube: InnerTube = .shared, now: @escaping @Sendable () -> Date = { .now }) {
        self.tube = tube
        self.now = now
    }

    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
        guard Self.isVideoID(track.id) else { throw LastWaveError.unplayable("This song is not on YouTube.") }
        let key = Key(id: track.id, isSmall: quality == .low)
        if fresh {
            cooling = cooling.filter { $0.value > now() }
            for key in [Key(id: track.id, isSmall: true), Key(id: track.id, isSmall: false)] {
                if let failed = cache.removeValue(forKey: key) {
                    cooling["\(track.id)|\(failed.client)"] = now().addingTimeInterval(Self.cooldown)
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
        let rested = Self.clients.filter { (cooling["\(key.id)|\($0.id)"] ?? .distantPast) <= now() }
        let deadline = now().addingTimeInterval(24)
        var reason: String?
        for client in rested.isEmpty ? Self.clients : rested where now() < deadline {
            let root: JSONNode
            do {
                root = JSONNode(try await tube.post("player", Self.playerFields(key.id, client), as: client, attempts: 1, timeout: 8))
            } catch let error as URLError where error.code == .notConnectedToInternet {
                throw error
            } catch {
                continue
            }
            let candidates = Self.candidates(in: root, client: client, isSmall: key.isSmall, now: now())
            if candidates.isEmpty {
                let answer = root["playabilityStatus", "reason"].string
                if let answer, Self.isGone(answer) { throw LastWaveError.unplayable(answer) }
                reason = reason ?? answer
            }
            for candidate in candidates {
                if let stream = await checked(candidate, isSmall: key.isSmall) {
                    return Found(stream: stream, client: client.id, foundAt: now())
                }
            }
        }
        throw LastWaveError.unplayable(reason ?? "YouTube has no playable audio for this song.")
    }

    // MARK: Video

    /// Picture and sound together. HLS adapts to the connection; the plain file is a small one.
    func video(id: String) async throws -> MusicVideo {
        guard Self.isVideoID(id) else { throw LastWaveError.unplayable("This video is not on YouTube.") }
        var file: MusicVideo?
        var reason: String?
        for client in Self.clients {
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

    /// Clients that get plain addresses without a token or a signature to solve, best first.
    static let clients: [InnerTube.Client] = {
        let appleKey = "AIzaSyB-63vPrdThhKuerbB2N_l7Kwwcxj6yUAc"
        let questAgent = "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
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
            InnerTube.Client(
                id: "ANDROID_VR", name: "ANDROID_VR", number: "28", version: "1.65.10", key: "AIzaSyD-p045F_WzU-vA_YgX20SCx4KAo",
                userAgent: questAgent,
                device: [
                    "osName": "Android", "osVersion": "12L", "deviceMake": "Oculus", "deviceModel": "Quest 3",
                    "androidSdkVersion": "32", "userAgent": questAgent,
                ]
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

    /// Playable streams in the order to try them. `isSmall` asks for the lowest bitrate instead of the highest.
    static func candidates(in root: JSONNode, client: InnerTube.Client, isSmall: Bool, now: Date) -> [AudioStream] {
        let data = root["streamingData"]
        let answerExpiry = data["expiresInSeconds"].double.map { now.addingTimeInterval($0) }

        let formats = data["adaptiveFormats"].array.filter { isAAC($0, in: "audio/mp4") }
            + (client.isProgressive ? data["formats"].array.filter { isAAC($0, in: "video/mp4") } : [])
        let ranked = formats
            .compactMap { format in address(format).map { (format, $0) } }
            .sorted { left, right in
                // Dubs and the "stable volume" version share an itag with the real master.
                let (first, second) = (detour(left.0), detour(right.0))
                if first != second { return first < second }
                let (a, b) = (left.0["bitrate"].int ?? 0, right.0["bitrate"].int ?? 0)
                return isSmall ? a < b : a > b
            }

        var streams = ranked.prefix(3).map { format, url in
            let isVideo = format["mimeType"].string?.hasPrefix("video/") ?? false
            return AudioStream(
                source: .remote(url, headers: client.mediaHeaders),
                quality: StreamQuality(
                    codec: .aac, sampleRate: format["audioSampleRate"].double,
                    bitrate: isVideo ? nil : format["averageBitrate"].int ?? format["bitrate"].int
                ),
                provider: "YouTube Music",
                expiresAt: expiry(of: url, answer: answerExpiry, now: now),
                gain: attenuation(format["loudnessDb"].double),
                duration: format["approxDurationMs"].double.map { $0 / 1000 }
            )
        }
        if let url = data["hlsManifestUrl"].string.flatMap(URL.init(string:)), url.scheme == "https" {
            streams.append(AudioStream(
                source: .hls(url, headers: client.mediaHeaders),
                quality: StreamQuality(codec: .aac),
                provider: "YouTube Music",
                expiresAt: expiry(of: url, answer: answerExpiry, now: now),
                gain: attenuation(data["adaptiveFormats"].array.lazy.compactMap { $0["loudnessDb"].double }.first)
            ))
        }
        return streams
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
        guard let expiresAt = stream.expiresAt, expiresAt.timeIntervalSince(now()) > Self.expiryMargin else { return nil }
        switch stream.source {
        case .remote(let url, let headers):
            return await serves(url, headers: headers) ? stream : nil
        case .hls(let url, let headers):
            guard let audio = await audioPlaylist(in: url, headers: headers, isSmall: isSmall) else { return nil }
            var stream = stream
            stream.source = .hls(audio, headers: headers)
            return stream
        case .file, .hybrid:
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
