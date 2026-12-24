import Foundation
import Synchronization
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
    private static func player(host: String = "a", life: Int = 21_600, id: String = "AAAAAAAAAAA") -> Data {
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
        \(audio(251, #"audio/webm; codecs=\"opus\""#, 160_000)),
        \(audio(140, #"audio/mp4; codecs=\"mp4a.40.2\""#, 130_500, #","isDrc":true"#)),
        \(audio(139, #"audio/mp4; codecs=\"mp4a.40.5\""#, 50_000)),
        \(audio(140, #"audio/mp4; codecs=\"mp4a.40.2\""#, 130_000)),
        \(audio(141, #"audio/mp4; codecs=\"mp4a.40.2\""#, 256_000, #","audioTrack":{"audioIsDefault":false}"#))
        ]}}
        """.utf8)
    }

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
        #expect(order.map(\.quality.bitrate) == [129_000, 49_000, 129_500, nil])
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
            case "ANDROID_VR 1.65.10": (500, Data())
            default: (200, Self.player())
            }
        }, probe: { $0.url?.host() == "blocked.example" ? 403 : 206 })
        let stream = try await YouTubeStreamResolver(tube: fake.tube, now: { Self.start }).stream(for: track, quality: .high, fresh: false)
        #expect(await fake.calls.map(\.clientVersion) == ["VISIONOS 0.1", "VISIONOS 1.02", "ANDROID_VR 1.65.10", "IOS_PRODUCER 0.10"])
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

    @Test func resendsOnceWithoutTheVisitorAfterA400() async throws {
        let fake = FakeYouTube(answer: { request in
            request.value(forHTTPHeaderField: "X-Goog-Visitor-Id") == nil ? (200, Self.player()) : (400, Data())
        })
        _ = try await YouTubeStreamResolver(tube: fake.tube, now: { Self.start }).stream(for: track, quality: .high, fresh: false)
        let calls = await fake.calls
        #expect(calls.map(\.clientVersion) == ["VISIONOS 0.1", "VISIONOS 0.1"])
        #expect(calls.first?.value(forHTTPHeaderField: "X-Goog-Visitor-Id") == "VISITOR0123456789=")
        #expect(calls.last?.json["context", "client", "gl"].string == "US")
        #expect(calls.last?.json["context", "client", "visitorData"].exists == false)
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
