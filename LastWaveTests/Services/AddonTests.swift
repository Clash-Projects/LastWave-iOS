import Foundation
import Testing
@testable import LastWave

private final class MemoryStorage: Sendable {
    let data = Mutex<Data?>(nil)
    let isLocked = Mutex(false)

    var storage: SecretStorage {
        SecretStorage(
            load: { [self] in
                if isLocked.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
                return data.withLock { $0 }
            },
            save: { [self] new in data.withLock { $0 = new } }
        )
    }
}

private let sampleHit = #"{"id":42,"title":"Song","artist":"Artist","duration":"200"}"#

struct AddonProtocolTests {
    @Test(arguments: [
        ("https://addons.example.org", "https://addons.example.org"),
        ("  addons.example.org/manifest.json\n", "https://addons.example.org"),
        ("https://Addons.Example.org/a/ToKen/manifest.json?x=1#top", "https://addons.example.org/a/ToKen"),
        ("\u{200B}https://addons.example.org/a/t/search/", "https://addons.example.org/a/t"),
        ("https://addons.example.org//", "https://addons.example.org"),
    ])
    func addressesAreNormalised(pasted: String, expected: String) throws {
        #expect(try AddonAddress.base(from: pasted).absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "http://addons.example.org", "ftp://addons.example.org", "hello"])
    func badAddressesAreRefused(pasted: String) {
        #expect(throws: LastWaveError.self) { try AddonAddress.base(from: pasted) }
    }

    @Test func signatureMatchesAFixedVector() throws {
        // Computed with Python's hmac module.
        let url = try #require(URL(string: "https://addons.example.org/a/test-token/search?q=x"))
        let headers = AddonSignature.headers(for: url, secret: "test-secret", at: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(headers["X-LW-TS"] == "1700000000")
        #expect(headers["X-LW-Sign"] == "12ba840ddfec8325eb440fbeb79164d37fb117ebbd1678583146d79fc33ddf3f")
        let open = try #require(URL(string: "https://addons.example.org/search"))
        #expect(AddonSignature.headers(for: open, secret: "test-secret").isEmpty)
        #expect(AddonSignature.headers(for: url, secret: nil).isEmpty)
    }

    @Test func qualityIsSentInTheAddonsWords() throws {
        let manifest = AddonManifest(try addonJSON("""
        {"id":"a","settings":[
          {"key":"quality","default":"HIGH","options":[{"value":"HIGH"},{"value":"LOSSLESS"},{"value":"HI_RES_LOSSLESS"}]},
          {"key":"region","default":"US"},{"key":"broken"},7]}
        """))
        func query(_ quality: AudioQuality) -> [String: String] {
            Dictionary(AddonManifest.query(for: quality, atmos: false, manifest: manifest)) { $1 }
        }
        #expect(query(.hiRes) == ["quality": "HI_RES_LOSSLESS", "region": "US", "atmos": "none"])
        #expect(query(.low)["quality"] == "HIGH")
        #expect(AddonManifest.word(for: .lossless, in: ["mp3", "flac"]) == "flac")
        #expect(AddonManifest.word(for: .hiRes, in: ["LOSSLESS", "HIGH"]) == "LOSSLESS")
        #expect(AddonManifest.word(for: .high, in: ["LOSSLESS"]) == nil)
        let plain = AddonManifest.query(for: .lossless, atmos: true, manifest: nil)
        #expect(Dictionary(plain) { $1 } == ["quality": "lossless", "atmos": "auto"])
    }

    @Test(arguments: [
        (#"{"bitDepth":24,"sampleRate":96000}"#, 24, 96_000.0),
        (#"{"bits":"24","sample_rate":"48"}"#, 24, 48_000),
        (#"{"metadata":{"bit_depth_rate":"24/192"},"bitDepth":16}"#, 24, 192_000),
        (#"{"quality":"LOSSLESS","streamInfo":{"bitsPerSample":24,"samplingRate":88.2}}"#, 24, 88_200),
        (#"{"audioQuality":"FLAC 16bit / 44.1kHz"}"#, 16, 44_100),
    ] as [(String, Int, Double)])
    func qualityIsReadFromManySpellings(text: String, depth: Int, rate: Double) throws {
        let json = try addonJSON(text)
        #expect(json.bitDepth == depth)
        #expect(json.sampleRate == rate)
    }

    @Test func unmeasuredQualityStaysUnknown() throws {
        let json = try addonJSON(#"{"url":"https://a.example/x","codec":"flac","bitrate":320000}"#)
        #expect(json.bitDepth == nil)
        #expect(json.sampleRate == nil)
    }

    @Test(arguments: [#"[\#(sampleHit),{"id":""},5]"#, #"{"results":[\#(sampleHit)]}"#, #"{"items":[\#(sampleHit)],"data":null}"#])
    func searchAnswersComeInManyShapes(text: String) throws {
        let tracks = AddonTrack.list(from: try addonJSON(text))
        #expect(tracks.map(\.id) == ["42"])
        #expect(tracks.first?.song.duration == 200)
    }

    @Test func hybridPlansAreChecked() throws {
        let good = #"{"stream":{"hybrid":{"cdnUrl":"https://cdn.example/x","initRange":{"start":0,"end":99},"ranges":[{"start":100,"end":"199"}],"key":"00112233445566778899aabbccddeeff","encrypted":true}}}"#
        let plan = try #require(AddonAnswer(try addonJSON(good))?.hybrid)
        #expect(plan.ranges == [HybridRange(start: 100, end: 199)])
        #expect(plan.ivSize == 16)
        for (part, bad) in [("00112233445566778899aabbccddeeff", ""), ("aabbccddeeff", "aabbccddee"), ("\"end\":99", "\"end\":-1"), ("https://cdn", "http://cdn")] {
            #expect(AddonAnswer(try addonJSON(good.replacingOccurrences(of: part, with: bad)))?.hybrid == nil)
        }
    }

    @Test func aBusyAddonIsNotWaitedForLong() {
        #expect(AddonClient.busyWait(retryAfter: "30") == .seconds(2))
        #expect(AddonClient.busyWait(retryAfter: nil) == .seconds(1))
        #expect(AddonClient.busyWait(retryAfter: "-5") == .zero)
    }
}

@MainActor
struct AddonStoreTests {
    private let server = ServiceStub { request in
        request.url?.host() == "down.example.org"
            ? .init(status: 500)
            : .init(body: #"{"id":"x","name":"Test Addon","version":"1.2","resources":["search","stream"]}"#)
    }

    @Test func installsOnceAndSurvivesARelaunch() async throws {
        let memory = MemoryStorage()
        let store = AddonStore(storage: memory.storage, secret: nil, fetch: server.fetch)
        let addon = try await store.install(from: "one.example.org/a/token/manifest.json")
        #expect(addon.name == "Test Addon")
        #expect(store.health(of: addon.id) == .ok("HTTP 200 · Test Addon v1.2"))
        await #expect(throws: LastWaveError.invalidInput("Test Addon is already installed.")) {
            try await store.install(from: "https://ONE.example.org/a/token/")
        }
        try await store.install(from: "two.example.org")
        store.move(fromOffsets: [1], toOffset: 0)
        store.setEnabled(addon.id, false)

        let reloaded = AddonStore(storage: memory.storage, secret: nil, fetch: server.fetch)
        #expect(reloaded.addons.map(\.host) == ["two.example.org", "one.example.org"])
        #expect(reloaded.sources().count == 1)
    }

    @Test func aDeadAddressIsNotInstalled() async {
        let store = AddonStore(storage: MemoryStorage().storage, secret: nil, fetch: server.fetch)
        await #expect(throws: LastWaveError.self) { try await store.install(from: "down.example.org") }
        #expect(store.addons.isEmpty)
    }

    @Test func aRefusalSaysSo() async {
        let store = AddonStore(storage: MemoryStorage().storage, secret: "test-secret", fetch: { request in
            let url = try #require(request.url)
            return (Data(), try #require(HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)))
        })
        await #expect(throws: LastWaveError.notFound("The addon couldn't be added. The addon refused this app or address (403).")) {
            try await store.install(from: "one.example.org/a/token")
        }
    }

    @Test func aLockedKeychainIsNeverOverwritten() async throws {
        let memory = MemoryStorage()
        try await AddonStore(storage: memory.storage, secret: nil, fetch: server.fetch).install(from: "one.example.org")
        memory.isLocked.withLock { $0 = true }
        let store = AddonStore(storage: memory.storage, secret: nil, fetch: server.fetch)
        store.move(fromOffsets: [], toOffset: 0)
        await #expect(throws: LastWaveError.self) { try await store.install(from: "two.example.org") }
        memory.isLocked.withLock { $0 = false }
        #expect(store.sources().count == 1)
    }
}

@MainActor
struct AddonStreamResolverTests {
    private nonisolated static let flac = #"{"url":"https://cdn.example/track.flac","codec":"flac","bitDepth":16,"sampleRate":44100}"#

    /// A resolver over one addon per host, in order. `answer` gets the host and the path.
    private func makeResolver(
        hosts: [String] = ["one.example.org"],
        turn: Duration = .seconds(5),
        answer: @escaping @Sendable (String, String) async throws -> ServiceStub.Answer
    ) async throws -> (resolver: AddonStreamResolver, server: ServiceStub) {
        let server = ServiceStub { request in
            let host = request.url?.host() ?? "", path = request.url?.path ?? ""
            if path == "/manifest.json" { return .init(body: #"{"name":"\#(host)"}"#) }
            return try await answer(host, path)
        }
        let store = AddonStore(storage: MemoryStorage().storage, secret: nil, fetch: server.fetch)
        for host in hosts { try await store.install(from: host) }
        return (AddonStreamResolver(store: store, turn: turn), server)
    }

    private nonisolated static func hits(_ tracks: String...) -> ServiceStub.Answer {
        .init(body: #"{"tracks":[\#(tracks.joined(separator: ","))]}"#)
    }

    private let wanted = stubTrack("Blinding Lights", by: "The Weeknd", album: "After Hours", duration: 200)
    private nonisolated static let hit = #"{"id":"dQw4w9WgXcQ","title":"Blinding Lights","artist":"The Weeknd","album":"After Hours","duration":200}"#

    @Test func aMatchPlaysWhateverItsIDLooksLike() async throws {
        let (resolver, server) = try await makeResolver { _, path in path == "/search" ? Self.hits(Self.hit) : .init(body: Self.flac) }
        let stream = try await resolver.stream(for: wanted, quality: .lossless, fresh: false)
        #expect(stream.source == .remote(try #require(URL(string: "https://cdn.example/track.flac")), headers: [:]))
        #expect(stream.quality == StreamQuality(codec: .flac, bitDepth: 16, sampleRate: 44_100))
        #expect(stream.provider == "one.example.org")
        let request = try #require(server.requests(to: "/stream/dQw4w9WgXcQ").first)
        #expect(request.value(forHTTPHeaderField: "X-LW-Intent") == "stream")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "LastWave-Player/1.0")

        // Asked again soon, both answers come from memory; a dead stream asks the addon again.
        _ = try await resolver.stream(for: wanted, quality: .lossless, fresh: false)
        #expect(server.requests(to: "/stream").count == 1)
        _ = try await resolver.stream(for: wanted, quality: .lossless, fresh: true)
        #expect(server.requests(to: "/stream").count == 2)
    }

    @Test func theWrongSongIsWorseThanNone() async throws {
        let (resolver, _) = try await makeResolver { _, path in
            path == "/search"
                ? Self.hits(#"{"id":"1","title":"Blinding Lights (Live)","artist":"The Weeknd","duration":200}"#)
                : .init(body: Self.flac)
        }
        await #expect(throws: LastWaveError.self) { try await resolver.stream(for: wanted, quality: .lossless, fresh: false) }
    }

    @Test func theNextAddonIsAskedWhenOneIsSlowOrBroken() async throws {
        let hosts = ["slow.example.org", "broken.example.org", "good.example.org"]
        let (resolver, _) = try await makeResolver(hosts: hosts, turn: .milliseconds(100)) { host, path in
            switch host {
            case "slow.example.org": try await Task.sleep(for: .seconds(20))
            case "broken.example.org": return .init(status: 500)
            default: break
            }
            return path == "/search" ? Self.hits(Self.hit) : .init(body: Self.flac)
        }
        let start = ContinuousClock.now
        let stream = try await resolver.stream(for: wanted, quality: .lossless, fresh: false)
        #expect(stream.provider == "good.example.org")
        #expect(start.duration(to: .now) < .seconds(5))
    }

    @Test func theFirstAddonWinsWhenBothHaveIt() async throws {
        let (resolver, server) = try await makeResolver(hosts: ["one.example.org", "two.example.org"]) { _, path in
            path == "/search" ? Self.hits(Self.hit) : .init(body: Self.flac)
        }
        #expect(try await resolver.stream(for: wanted, quality: .lossless, fresh: false).provider == "one.example.org")
        #expect(server.requests(to: "/search").allSatisfy { $0.url?.host() == "one.example.org" })
    }

    @Test func aBusyAddonIsAskedOnceMore() async throws {
        let calls = Mutex(0)
        let (resolver, _) = try await makeResolver { _, path in
            guard path == "/search" else { return .init(body: Self.flac) }
            let count = calls.withLock { $0 += 1; return $0 }
            return count == 1 ? .init(status: 429, headers: ["Retry-After": "0"]) : Self.hits(Self.hit)
        }
        _ = try await resolver.stream(for: wanted, quality: .lossless, fresh: false)
        #expect(calls.withLock { $0 } == 2)
    }

    @Test func dashOnlyAnswersAreNoResult() async throws {
        let (resolver, _) = try await makeResolver { _, path in
            path == "/search"
                ? Self.hits(Self.hit)
                : .init(body: #"{"dataUrl":"data:application/dash+xml;base64,AAAA","url":"https://cdn.example/m.mpd","format":"dash"}"#)
        }
        await #expect(throws: LastWaveError.unplayable("None of your addons has this song.")) {
            try await resolver.stream(for: wanted, quality: .lossless, fresh: false)
        }
    }

    @Test func hiResLooksPastACDMasterButKeepsItWhenThereIsNothingBetter() async throws {
        let cd = Self.hit
        let master = Self.hit.replacingOccurrences(of: "dQw4w9WgXcQ", with: "9").replacingOccurrences(of: "}", with: #","audioQuality":"HI_RES_LOSSLESS"}"#)
        let hiRes = Self.flac.replacingOccurrences(of: "16", with: "24").replacingOccurrences(of: "44100", with: "96000")
        for (tracks, expected) in [([cd, master], 24), ([cd], 16)] {
            let (resolver, server) = try await makeResolver { _, path in
                switch path {
                case "/search": .init(body: "[\(tracks.joined(separator: ","))]")
                case "/stream/9": .init(body: hiRes)
                default: .init(body: Self.flac)
                }
            }
            #expect(try await resolver.stream(for: wanted, quality: .hiRes, fresh: false).quality.bitDepth == expected)
            #expect(server.requests(to: "/stream").count == 1)
        }
    }

    @Test func aDataSaverRequestIsNeverAnsweredWithABigFile() async throws {
        let (resolver, _) = try await makeResolver { _, path in path == "/search" ? Self.hits(Self.hit) : .init(body: Self.flac) }
        await #expect(throws: LastWaveError.self) { try await resolver.stream(for: wanted, quality: .low, fresh: false) }
    }
}

struct DashManifestTests {
    @Test func segmentTemplateBecomesSegmentAddresses() throws {
        let xml = """
        <MPD><Period><AdaptationSet><Representation codecs="flac">\
        <SegmentTemplate timescale="96000" initialization="https://cdn.example/0.mp4?sig=a&amp;b=c" \
        media="https://cdn.example/$Number$.mp4?sig=a&amp;b=c" startNumber="1">\
        <SegmentTimeline><S d="380928" r="88"/><S d="112276"/></SegmentTimeline>\
        </SegmentTemplate></Representation></AdaptationSet></Period></MPD>
        """
        let plan = try #require(DashManifest.plan(from: xml, base: nil))
        #expect(plan.initialization.absoluteString == "https://cdn.example/0.mp4?sig=a&b=c")
        #expect(plan.segments.count == 90)
        #expect(plan.segments.first?.absoluteString == "https://cdn.example/1.mp4?sig=a&b=c")
        #expect(plan.segments.last?.absoluteString == "https://cdn.example/90.mp4?sig=a&b=c")
    }

    @Test func paddedNumbersAndRelativeAddresses() throws {
        let xml = """
        <MPD><Period><SegmentTemplate initialization="init.mp4" media="seg-$Number%04d$.m4s" startNumber="7">\
        <SegmentTimeline><S d="100" r="1"/></SegmentTimeline></SegmentTemplate></Period></MPD>
        """
        let plan = try #require(DashManifest.plan(from: xml, base: URL(string: "https://cdn.example/a/manifest.mpd")))
        #expect(plan.segments.map(\.lastPathComponent) == ["seg-0007.m4s", "seg-0008.m4s"])
    }
}
