import Foundation

/// Finds a song on the installed addons. They are asked in the user's order, and a slow one loses its turn.
struct AddonStreamResolver: StreamResolving {
    private let store: AddonStore
    /// Asks addons with their download intent, which some of them treat differently.
    private let forDownloads: Bool
    /// How long each addon but the last may take before the next one is asked.
    private let turn: Duration

    init(store: AddonStore, forDownloads: Bool = false, turn: Duration = .seconds(5)) {
        self.store = store
        self.forDownloads = forDownloads
        self.turn = turn
    }

    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
        let song = SongIdentity(track)
        let sources = await store.sources()
        if track.podcast == nil, !sources.isEmpty, !song.title.isEmpty, !song.artist.isEmpty {
            let search = AddonSearch(song: song, quality: quality, forDownloads: forDownloads, fresh: fresh)
            let found = try? await ServiceHTTP.withDeadline(.seconds(30)) { [turn] () async throws -> AudioStream? in
                for (index, source) in sources.enumerated() {
                    let ask: @Sendable () async throws -> AudioStream? = {
                        try await search.stream(from: source.client, named: source.name)
                    }
                    let isLast = index == sources.count - 1
                    let stream = if isLast {
                        try? await ask()
                    } else {
                        try? await ServiceHTTP.withDeadline(turn, ask)
                    }
                    if let stream { return stream }
                    try Task.checkCancellation()
                }
                return nil
            }
            if let found { return found }
            try Task.checkCancellation()
        }
        throw LastWaveError.unplayable("None of your addons has this song.")
    }
}

/// One song looked up on one addon at a time.
private struct AddonSearch: Sendable {
    let song: SongIdentity
    let quality: AudioQuality
    let forDownloads: Bool
    let fresh: Bool

    /// Nil when the addon does not have the song in a form iOS plays. Throws when the addon cannot be reached.
    func stream(from client: AddonClient, named name: String) async throws -> AudioStream? {
        if await client.isResting, !fresh { return nil }
        let candidates = try await candidates(from: client)
        if candidates.isEmpty { return nil }

        // The best answer so far that was below what its tier asked for.
        var fallback: AudioStream?
        for tier in tiers {
            if let fallback, fallback.quality.isLossless, tier == .lossless || tier == .high { return fallback }
            for candidate in pool(for: tier, from: candidates) {
                // Addons answer a hi-res request for a CD master with the CD file: only a hit that claims more is worth asking.
                if fallback != nil, tier == .atmos ? !candidate.isAtmos : tier == .hiRes && !candidate.isHiRes { break }
                guard let answer = try await answer(for: candidate, tier: tier, from: client) else { continue }
                var stream = makeStream(from: answer, candidate: candidate, tier: tier, provider: name)
                if stream == nil {
                    stream = await dashStream(from: answer, candidate: candidate, tier: tier, provider: name)
                }
                guard let stream else { continue }
                if isSatisfied(by: stream.quality, tier: tier) { return stream }
                fallback = fallback ?? stream
            }
        }
        return fallback
    }

    private var tiers: [AudioQuality] {
        switch quality {
        case .atmos: [.atmos, .hiRes, .lossless, .high]
        case .hiRes: [.hiRes, .lossless, .high]
        case .lossless: [.lossless, .hiRes, .high]
        case .high, .low: [quality]
        }
    }

    private func candidates(from client: AddonClient) async throws -> [AddonTrack] {
        let wantsAtmos = quality == .atmos
        for query in SongMatcher.queries(for: song) {
            let hits: [AddonTrack]
            do {
                hits = try await client.search(query, quality: wantsAtmos ? .lossless : quality, atmos: wantsAtmos, fresh: fresh)
            } catch is LastWaveError {
                // The addon answered, so only this query failed.
                continue
            }
            // Another query could return one language alone and look certain, so an ambiguous answer ends the search.
            guard let matches = SongMatcher.matches(for: song, in: hits, preferringAtmos: wantsAtmos) else { return [] }
            if !matches.isEmpty { return matches }
        }
        return []
    }

    private func pool(for tier: AudioQuality, from candidates: [AddonTrack]) -> ArraySlice<AddonTrack> {
        let fitting = candidates.filter { $0.isAtmos == (tier == .atmos) }
        var pool = fitting.isEmpty ? candidates : fitting
        // Few searches say which songs have Atmos, but those that do are usually hi-res as well.
        if tier == .hiRes || tier == .atmos { pool = pool.filter(\.isHiRes) + pool.filter { !$0.isHiRes } }
        return switch tier {
        case .atmos: pool.prefix(3)
        case .hiRes where quality != .lossless: pool.prefix(4)
        default: pool.prefix(2)
        }
    }

    private func answer(for candidate: AddonTrack, tier: AudioQuality, from client: AddonClient) async throws -> AddonAnswer? {
        // Some addons refuse the download intent for songs that they do stream.
        for asDownload in forDownloads && tier != .atmos ? [true, false] : [false] {
            for attempt in 0..<2 {
                do {
                    return try await client.stream(candidate.id, quality: tier, asDownload: asDownload, fresh: fresh)
                } catch LastWaveError.http(let status) where status >= 500 && attempt == 0 {
                    try await Task.sleep(for: .milliseconds(150))
                } catch let error as URLError {
                    if attempt == 1 || error.code == .cancelled { throw error }
                    try await Task.sleep(for: .milliseconds(150))
                } catch is LastWaveError {
                    break
                }
            }
        }
        return nil
    }

    private func isSatisfied(by quality: StreamQuality, tier: AudioQuality) -> Bool {
        switch tier {
        case .atmos: return quality.isAtmos
        case .hiRes where self.quality != .lossless:
            // An answer that does not say what it is gets the benefit of the doubt.
            return quality.isLossless && ((quality.bitDepth ?? 24) > 16 || (quality.sampleRate ?? 0) > 48_000)
        default: return true
        }
    }

    private func makeStream(from answer: AddonAnswer, candidate: AddonTrack, tier: AudioQuality, provider: String) -> AudioStream? {
        let source: StreamSource
        var address: URL?
        // A plain FLAC needs no decryption or manifest, so it wins when offered.
        if tier != .atmos, let flac = answer.urls.first(where: { Self.isPlayable($0, answer) && $0.pathExtension.lowercased() == "flac" }) {
            source = .remote(flac, headers: [:])
            address = flac
        } else if let plan = answer.hybrid {
            source = .hybrid(plan)
        } else if let url = (answer.urls + [candidate.streamURL].compactMap { $0 }).first(where: { Self.isPlayable($0, answer) }) {
            let isHLS = url.path.lowercased().contains(".m3u8") || answer.format.contains("hls") || answer.format.contains("m3u8")
            source = isHLS ? .hls(url, headers: [:]) : .remote(url, headers: [:])
            address = url
        } else {
            return nil
        }

        let codec = Self.codec(of: answer, at: address, tier: tier)
        let path = address?.path.lowercased() ?? ""
        let isAtmos = answer.isAtmos || codec == .eac3 || ["atmos", "eac3", "ec-3"].contains { path.contains($0) }
        // A stereo request must never come home as Dolby.
        if isAtmos, quality != .atmos || tier != .atmos { return nil }

        let depth = answer.bitDepth ?? candidate.bitDepth
        let isLossyCodec = [.aac, .mp3, .opus].contains(codec)
        let isLossless = !isLossyCodec && (codec == .flac || codec == .alac || (depth ?? 0) > 16 || (answer.sampleRate ?? 0) > 48_000)
        let isLossy = !isAtmos && !isLossless && (isLossyCodec || answer.isMarkedLossy || tier == .high || tier == .low)
        // The two lossy choices exist to save data, so a bigger file is not an answer to them.
        if tier == .high, !isLossy || (answer.bitrate ?? 320_000) <= 160_000 { return nil }
        if tier == .low, !isLossy || (answer.bitrate ?? 96_000) > 160_000 { return nil }

        return AudioStream(
            source: source,
            quality: StreamQuality(
                codec: isAtmos ? .eac3 : codec,
                bitDepth: isLossy || isAtmos ? nil : depth,
                sampleRate: answer.sampleRate,
                bitrate: answer.bitrate,
                isAtmos: isAtmos
            ),
            provider: provider
        )
    }

    /// A DASH answer, turned into segments the player can reassemble. Without this a lossless
    /// DASH answer was refused and the ladder fell through to the lossy tier, so a Hi-Res addon
    /// played (and labelled) AAC.
    private func dashStream(from answer: AddonAnswer, candidate: AddonTrack, tier: AudioQuality, provider: String) async -> AudioStream? {
        guard tier == .hiRes || tier == .lossless || tier == .atmos else { return nil }
        let xml: String?
        if let manifestXML = answer.manifestXML {
            xml = manifestXML
        } else if let dashURL = answer.dashURL {
            xml = try? await Self.fetchManifest(dashURL)
        } else {
            xml = nil
        }
        guard let xml, let plan = DashManifest.plan(from: xml, base: answer.dashURL) else { return nil }
        let codec = Self.codec(of: answer, at: plan.segments.first, tier: tier)
        let isAtmos = answer.isAtmos || codec == .eac3
        if isAtmos, quality != .atmos || tier != .atmos { return nil }
        return AudioStream(
            source: .dash(plan),
            quality: StreamQuality(
                codec: isAtmos ? .eac3 : codec,
                bitDepth: isAtmos ? nil : answer.bitDepth ?? candidate.bitDepth,
                sampleRate: answer.sampleRate,
                bitrate: answer.bitrate,
                isAtmos: isAtmos
            ),
            provider: provider
        )
    }

    private static func fetchManifest(_ url: URL) async throws -> String {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("LastWave-Player", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await RangeFetcher.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_000_000,
              let text = String(data: data, encoding: .utf8) else {
            throw LastWaveError.badResponse("The addon sent a manifest that can't be read.")
        }
        return text
    }

    /// iOS plays neither DASH nor Ogg and WebM files, and App Transport Security blocks plain HTTP.
    private static func isPlayable(_ url: URL, _ answer: AddonAnswer) -> Bool {
        let path = url.path.lowercased()
        let kind = url.pathExtension.lowercased()
        if url.scheme?.lowercased() != "https" || ["mpd", "ogg", "opus", "webm"].contains(kind) { return false }
        if path.contains(".m3u8") || ["flac", "m4a", "mp4", "mp3", "aac", "wav"].contains(kind) { return true }
        return !path.contains("/mpd") && !path.contains("/manifest") && !answer.format.contains("dash")
    }

    private static func codec(of answer: AddonAnswer, at url: URL?, tier: AudioQuality) -> StreamQuality.Codec {
        let names: [(String, StreamQuality.Codec)] = [
            ("flac", .flac), ("alac", .alac), ("ec-3", .eac3), ("ec3", .eac3), ("eac3", .eac3), ("atmos", .eac3), ("dolby", .eac3),
            ("mp4a", .aac), ("aac", .aac), ("mp3", .mp3), ("opus", .opus),
        ]
        for text in [answer.codec, url?.pathExtension.lowercased() ?? "", answer.format] {
            if let known = names.first(where: { text.contains($0.0) }) { return known.1 }
        }
        // The protocol's default codec.
        return tier == .lossless || tier == .hiRes ? .flac : .unknown
    }
}

/// The segment addresses in a static DASH manifest that uses a SegmentTemplate.
/// Other shapes (SegmentList, SegmentBase, live) return nil and the ladder moves on.
enum DashManifest {
    static func plan(from xml: String, base: URL?) -> DashPlan? {
        guard let template = tag("SegmentTemplate", in: xml),
              let initialization = attribute("initialization", in: template),
              let media = attribute("media", in: template), media.contains("$Number")
        else { return nil }
        let start = attribute("startNumber", in: template).flatMap(Int.init) ?? 1
        let count = segmentCount(in: xml)
        guard count > 0, count <= 2_000,
              let initURL = address(initialization, base: base)
        else { return nil }
        var segments: [URL] = []
        for number in start..<(start + count) {
            guard let url = address(numbered(media, number), base: base) else { return nil }
            segments.append(url)
        }
        return DashPlan(initialization: initURL, segments: segments)
    }

    private static func segmentCount(in xml: String) -> Int {
        var total = 0
        var rest = Substring(xml)
        while let open = rest.range(of: "<S "), let close = rest[open.lowerBound...].firstIndex(of: ">") {
            let element = String(rest[open.lowerBound...close])
            if element.contains(" d=") || element.contains("d=\"") {
                total += 1 + (attribute("r", in: element).flatMap(Int.init) ?? 0)
            }
            rest = rest[rest.index(after: close)...]
        }
        return total
    }

    private static func numbered(_ media: String, _ number: Int) -> String {
        var text = media
        // $Number%04d$ style padding.
        while let start = text.range(of: "$Number%"), let end = text[start.upperBound...].range(of: "d$") {
            let width = Int(text[start.upperBound..<end.lowerBound]) ?? 0
            let digits = String(number)
            text = text.replacingCharacters(
                in: start.lowerBound..<end.upperBound,
                with: String(repeating: "0", count: max(0, width - digits.count)) + digits
            )
        }
        return text.replacingOccurrences(of: "$Number$", with: String(number))
    }

    private static func address(_ text: String, base: URL?) -> URL? {
        let decoded = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
        guard let url = URL(string: decoded, relativeTo: base)?.absoluteURL,
              url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    private static func tag(_ name: String, in xml: String) -> String? {
        guard let open = xml.range(of: "<" + name), let close = xml[open.lowerBound...].firstIndex(of: ">") else { return nil }
        return String(xml[open.lowerBound...close])
    }

    private static func attribute(_ name: String, in element: String) -> String? {
        guard let start = element.range(of: name + "=\""),
              let end = element[start.upperBound...].firstIndex(of: "\"") else { return nil }
        return String(element[start.upperBound..<end])
    }
}
