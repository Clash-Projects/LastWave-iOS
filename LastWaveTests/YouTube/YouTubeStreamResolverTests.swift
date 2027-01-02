import Foundation
import Testing
@testable import LastWave

struct YouTubeStreamResolverTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let track = Track(id: "AAAAAAAAAAA", title: "Song", artists: [])

    private final class TestClock: Sendable {
        private let value = Mutex(YouTubeStreamResolverTests.start)
        var now: Date { value.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { value.withLock { $0 += seconds } }
    }

    /// An answer in the shape the player gives, with made-up addresses that expire after `life` seconds.
    private static func player(host: String = "a", life: Int = 21_600, id: String = "AAAAAAAAAAA", hasShortOpus: Bool = false) -> Data {
        let expire = Int(start.timeIntervalSince1970) + life
        func audio(_ itag: Int, _ type: String, _ bitrate: Int, _ more: String = "") -> String {
            """
            {"itag":\(itag),"mimeType":"\(type)","bitrate":\(bitrate),"averageBitrate":\(bitrate - 1000),"audioSampleRate":"44100",
            "loudnessDb":3.5,"approxDurationMs":"213500","url":"https://\(host).example/\(id)/\(itag)?expire=\(expire)&clen=3400000"\(more)}
            """
        }
        return Data("""
        {"playabilityStatus":{"status":"OK"},"streamingData":{"expiresInSeconds":"21540",
        "hlsManifestUrl":"https://\(host).example/\(id)/master.m3u8",
        "formats":[{"itag":18,"mimeType":"video/mp4; codecs=\\"avc1.42001E, mp4a.40.2\\"","bitrate":500000,"url":"https://\(host).example/\(id)/18?expire=\(expire)"}],
        "adaptiveFormats":[
        \(audio(251, #"audio/webm; codecs=\"opus\""#, 160_000, hasShortOpus ? #","contentLength":"3400000""# : "")),
        \(audio(140, #"audio/mp4; codecs=\"mp4a.40.2\""#, 130_500, #","isDrc":true"#)),
        \(audio(139, #"audio/mp4; codecs=\"mp4a.40.5\""#, 50_000)),
        \(audio(140, #"audio/mp4; codecs=\"mp4a.40.2\""#, 130_000)),
        \(audio(141, #"audio/mp4; codecs=\"mp4a.40.2\""#, 256_000, #","audioTrack":{"audioIsDefault":false}"#))
        ]}}
        """.utf8)
    }

    /// An address that only the player script can open.
    private static let locked = Data("""
    {"streamingData":{"expiresInSeconds":"21540","adaptiveFormats":[{"itag":141,"mimeType":"audio/mp4; codecs=\\"mp4a.40.2\\"","bitrate":256000,
    "signatureCipher":"s=ABCDEFGH&sp=sig&url=https%3A%2F%2Fr1.googlevideo.com%2Fvideoplayback%3Fexpire%3D\(Int(start.timeIntervalSince1970) + 21_600)%26clen%3D6800000%26n%3Dabcdefgh"}]}}
    """.utf8)

    private static func refusal(_ reason: String) -> Data {
        Data(#"{"playabilityStatus":{"status":"ERROR","reason":"\#(reason)"}}"#.utf8)
    }

    private func path(_ stream: AudioStream) -> String? {
        guard case .remote(let url, _) = stream.source else { return nil }
        return url.lastPathComponent
    }

    @Test func picksAACForTheQuality() async throws {
        let fake = FakeYouTube(answer: { _ in (200, Self.player()) })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { Self.start })
        let best = try await resolver.stream(for: track, quality: .hiRes, fresh: false)
        #expect(path(best) == "140")
        #expect(best.quality == StreamQuality(codec: .aac, sampleRate: 44_100, bitrate: 129_000))
        #expect(best.gain == -3.5)
        #expect(best.duration == 213.5)
        // The answer's own lifetime is shorter than the address's.
        #expect(best.expiresAt == Self.start + 21_540)
        let small = try await resolver.stream(for: track, quality: .low, fresh: false)
        #expect(path(small) == "139")
        // Past the first MiB, where some clients' addresses stop working.
        #expect(await fake.probes.first?.value(forHTTPHeaderField: "Range") == "bytes=1048576-2097151")
    }

    @Test func triesOrdinaryVersionsBeforeLevelledAndDubbedOnes() throws {
        let client = YouTubeStreamResolver.clients[0]
        let order = YouTubeStreamResolver.candidates(in: JSONNode(Self.player()), client: client, isSmall: false, now: Self.start)
        #expect(order.map(\.stream.quality.bitrate) == [129_000, 49_000, 129_500, 255_000, nil])
    }

    @Test func cachesUntilShortlyBeforeExpiry() async throws {
        let clock = TestClock()
        let fake = FakeYouTube(answer: { _ in (200, Self.player(life: 1000)) })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { clock.now })
        _ = try await resolver.stream(for: track, quality: .high, fresh: false)
        clock.advance(800)
        _ = try await resolver.stream(for: track, quality: .lossless, fresh: false)
        #expect(await fake.calls.count == 1)
        clock.advance(100)
        // Expired, and this fake only hands out the same old address.
        await #expect(throws: LastWaveError.self) { try await resolver.stream(for: track, quality: .high, fresh: false) }
        #expect(await fake.calls.count > 1)
    }

    @Test func fallsBackInOrder() async throws {
        let fake = FakeYouTube(answer: { request in
            switch request.clientVersion {
            case "VISIONOS 0.1": (200, Self.refusal("Sign in to confirm you're not a bot"))
            case "VISIONOS 1.02": (200, Self.player(host: "blocked"))
            case "ANDROID_VR 1.65.10", "ANDROID_KIDS 7.36.1", "IOS 20.03.02": (500, Data())
            default: (200, Self.player())
            }
        }, probe: { $0.url?.host() == "blocked.example" ? 403 : 206 })
        let stream = try await YouTubeStreamResolver(tube: fake.tube, now: { Self.start }).stream(for: track, quality: .high, fresh: false)
        // The web players are left out: their script can't be had here.
        #expect(await fake.players == ["VISIONOS 0.1", "VISIONOS 1.02", "ANDROID_VR 1.65.10", "ANDROID_KIDS 7.36.1", "IOS 20.03.02", "IOS_PRODUCER 0.10"])
        guard case .remote(_, let headers) = stream.source else { Issue.record("not a file address"); return }
        #expect(headers["User-Agent"]?.contains("youtubeproducer") == true)
    }

    @Test func freshSkipsTheClientWhoseAddressFailed() async throws {
        let clock = TestClock()
        let fake = FakeYouTube(answer: { _ in (200, Self.player()) })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { clock.now })
        for fresh in [false, true, false] { _ = try await resolver.stream(for: track, quality: .high, fresh: fresh) }
        #expect(await fake.calls.map(\.clientVersion) == ["VISIONOS 0.1", "VISIONOS 1.02"])
        clock.advance(61)
        _ = try await resolver.stream(for: track, quality: .high, fresh: true)
        #expect(await fake.calls.last?.clientVersion == "VISIONOS 0.1")
    }

    @Test func replacesAVisitorThatYouTubeRefusesAndKeepsTheNewOne() async throws {
        let fake = FakeYouTube(answer: { request in
            if request.url?.lastPathComponent == "visitor_id" { return (200, Data(#"{"responseContext":{"visitorData":"FRESHVISITOR01234%3D"}}"#.utf8)) }
            return request.value(forHTTPHeaderField: "X-Goog-Visitor-Id") == "FRESHVISITOR01234%3D" ? (200, Self.player()) : (400, Data())
        })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { Self.start })
        _ = try await resolver.stream(for: track, quality: .high, fresh: false)
        // Once as it is, once in plain English, once as somebody new.
        #expect(await fake.players == ["VISIONOS 0.1", "VISIONOS 0.1", "VISIONOS 0.1"])
        _ = try await resolver.stream(for: Track(id: "BBBBBBBBBBB", title: "Other", artists: []), quality: .high, fresh: false)
        #expect(await fake.players.count == 4)
        #expect(await fake.calls.filter { $0.url?.lastPathComponent == "visitor_id" }.count == 1)
    }

    @Test func prefersOpusOnAFastLineUntilItFails() async throws {
        let fake = FakeYouTube(answer: { _ in (200, Self.player(hasShortOpus: true)) }, file: { _ in (206, Data(count: 262_144)) })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { Self.start })
        let opus = try await resolver.stream(for: track, quality: .high, fresh: false)
        #expect(path(opus) == "251")
        #expect(opus.quality.codec == .opus)
        // The same client's AAC comes next, and stays.
        for fresh in [true, false] { #expect(path(try await resolver.stream(for: track, quality: .high, fresh: fresh)) == "140") }
        #expect(await fake.players == ["VISIONOS 0.1", "VISIONOS 0.1"])
        let small = try await resolver.stream(for: track, quality: .low, fresh: false)
        #expect(path(small) == "139")
    }

    @Test func putsAClientLastThatKeepsFailing() async throws {
        let clock = TestClock()
        let fake = FakeYouTube(answer: { $0.clientVersion == "VISIONOS 0.1" ? (500, Data()) : (200, Self.player()) })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { clock.now })
        for song in 0..<4 {
            _ = try await resolver.stream(for: Track(id: "AAAAAAAAAA\(song)", title: "Song", artists: []), quality: .high, fresh: false)
        }
        #expect(await fake.players.suffix(2) == ["VISIONOS 1.02", "VISIONOS 1.02"])
        clock.advance(601)
        _ = try await resolver.stream(for: Track(id: "AAAAAAAAAA9", title: "Song", artists: []), quality: .high, fresh: false)
        #expect(await fake.players.suffix(2) == ["VISIONOS 0.1", "VISIONOS 1.02"])
    }

    @Test func goesOnUntilATokenOpensTheAddress() async throws {
        let fake = FakeYouTube(
            answer: { $0.clientVersion.hasPrefix("WEB_REMIX") && $0.url?.lastPathComponent == "player" ? (200, Self.locked) : (500, Data()) },
            probe: { $0.url?.query()?.hasSuffix("&pot=good") == true ? 206 : 403 },
            file: { $0.url?.path() == "/s/player/test/base.js" ? (200, YouTubePlayerScriptTests.source) : (404, Data()) }, hasScript: true
        )
        let resolver = YouTubeStreamResolver(tube: fake.tube, token: { video, visitor, isAccepted in
            guard video == "AAAAAAAAAAA", visitor == "VISITOR0123456789=" else { return nil }
            for token in ["bad", "worse", "good"] where await isAccepted(token) { return token }
            return nil
        }, now: { Self.start })
        let stream = try await resolver.stream(for: track, quality: .high, fresh: false)
        guard case .remote(let url, _) = stream.source else { Issue.record("not a file address"); return }
        #expect(url.query()?.hasSuffix("&pot=good") == true)
    }

    /// Made-up answers, because no real account may be used here.
    @Test func premiumAccountsGetTheirBetterFiles() async throws {
        let fake = FakeYouTube(
            answer: { $0.value(forHTTPHeaderField: "Authorization") == nil ? (200, Self.player()) : (200, Self.locked) },
            file: { $0.url?.path() == "/s/player/test/base.js" ? (200, YouTubePlayerScriptTests.source) : (404, Data()) }, hasScript: true
        )
        let box = SessionBox()
        box.current = YouTubeSession(cookies: ["SAPISID": "made-up", "SID": "made-up"])
        let resolver = YouTubeStreamResolver(tube: fake.tube, session: box, now: { Self.start })
        var stream: AudioStream?
        for song in 10..<90 where stream?.quality.bitrate != 256_000 {
            stream = try await resolver.stream(for: Track(id: "AAAAAAAAA\(song)", title: "Song", artists: []), quality: .high, fresh: false)
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .remote(let url, let headers) = stream?.source else { Issue.record("not a file address"); return }
        #expect(url.query()?.hasSuffix("n=paced-abcdefgh&sig=HGFEDCBA") == true)
        // The account is for YouTube itself, not for the hosts of the files.
        #expect(headers["Cookie"] == nil)
        #expect(await fake.probes.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil && $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    @Test func asksForTheReplacementOfARemovedVideo() async throws {
        let fake = FakeYouTube(answer: { request in
            if request.url?.lastPathComponent == "resolve_url" {
                return (200, Data(#"{"endpoint":{"watchEndpoint":{"videoId":"BBBBBBBBBBB"}}}"#.utf8))
            }
            return request.json["videoId"].string == "BBBBBBBBBBB"
                ? (200, Self.player(id: "BBBBBBBBBBB")) : (200, Self.refusal("This video has been removed by the uploader"))
        })
        let stream = try await YouTubeStreamResolver(tube: fake.tube, now: { Self.start }).stream(for: track, quality: .high, fresh: false)
        guard case .remote(let url, _) = stream.source else { Issue.record("not a file address"); return }
        #expect(url.path().contains("BBBBBBBBBBB"))
        // A removed video is not asked for again through the other clients.
        #expect(await fake.calls.count == 3)
    }

    @Test func saysWhyNothingPlays() async {
        let fake = FakeYouTube(answer: { _ in (200, Self.refusal("Video unavailable")) })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { Self.start })
        await #expect(throws: LastWaveError.unplayable("Video unavailable")) {
            try await resolver.stream(for: track, quality: .high, fresh: false)
        }
    }

    @Test func networkFailureIsNotReportedAsUnplayable() async {
        let fake = FakeYouTube(answer: { _ in (500, Data()) })
        let resolver = YouTubeStreamResolver(tube: fake.tube, now: { Self.start })
        await #expect(throws: LastWaveError.unplayable("YouTube could not be reached. Check your connection and try again.")) {
            try await resolver.stream(for: track, quality: .high, fresh: false)
        }
    }

    @Test func usesTheSoundOnlyPlaylistOfAManifest() {
        let manifest = """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://a.example/low.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default"
        #EXT-X-MEDIA:URI="https://a.example/good.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default"
        #EXT-X-STREAM-INF:BANDWIDTH=1,AUDIO="234"
        https://a.example/video.m3u8
        """
        #expect(YouTubeStreamResolver.audioPlaylist(in: manifest, isSmall: false)?.lastPathComponent == "good.m3u8")
        #expect(YouTubeStreamResolver.audioPlaylist(in: manifest, isSmall: true)?.lastPathComponent == "low.m3u8")
    }
}
