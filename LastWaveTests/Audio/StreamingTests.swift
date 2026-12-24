import AVFoundation
import Synchronization
import Testing
@testable import LastWave

@Suite(.serialized)
struct StreamingTests {
    private func encrypted(_ name: String, failures: [Int] = []) throws -> HybridPlan {
        let bytes = try Fixture.bytes("\(name)-cenc")
        let url = try StubServer.host(.init(data: Data(bytes), failures: failures))
        return try Fixture.plan(for: bytes, at: url, encrypted: true)
    }

    private func read(_ range: Range<Int64>, of media: StreamedMedia) async throws -> Data {
        var data = Data()
        while Int64(data.count) < range.upperBound - range.lowerBound {
            let part = try await media.data(at: range.lowerBound + Int64(data.count))
            data += part.prefix(Int(range.upperBound - range.lowerBound) - data.count)
        }
        return data
    }

    private func soundData(_ bytes: [UInt8]) throws -> [[UInt8]] {
        try bytes.boxes(in: 0..<bytes.count).filter { $0.type == "mdat" }.map { Array(bytes[$0.content]) }
    }

    @Test(arguments: ["flac", "aac"])
    func decryptedFileDecodesToTheOriginalSound(name: String) async throws {
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "song.m4a")
        let steps = Mutex<[Double]>([])
        try await HybridFileWriter(session: StubServer.session).write(encrypted(name), to: file) { step in steps.withLock { $0.append(step) } }

        let written = [UInt8](try Data(contentsOf: file))
        let content = try #require(try written.box("mdat", in: 0..<written.count)).content
        #expect(try soundData(Array(written[content])) == soundData(Fixture.bytes("\(name)-clear")))
        #expect(try written.box("moov", "mvex", in: 0..<written.count) == nil)
        let samples = try await Fixture.samples(of: file)
        #expect(samples.count > 44_100 * 4 * 2)
        #expect(try await samples == Fixture.samples(of: Fixture.url("\(name)-clear")))
        #expect(steps.withLock { $0 == $0.sorted() && $0.last == 1 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()) == ["song.m4a"])
    }

    @Test func anyRangeMatchesTheWholeFile() async throws {
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "song.m4a")
        let plan = try encrypted("flac")
        try await HybridFileWriter(session: StubServer.session).write(plan, to: file) { _ in }
        let whole = try Data(contentsOf: file)

        let media = StreamedMedia(plan, session: StubServer.session)
        let layout = try await media.layout()
        #expect(layout.length == Int64(whole.count))
        #expect(layout.pieces.count == plan.ranges.count)
        var ranges: [Range<Int64>] = [0..<2, 0..<layout.length]
        for piece in layout.pieces { ranges.append(piece.offset - 5..<piece.offset + 5) }
        var random = SeededGenerator(state: 7)
        for _ in 0..<40 {
            let start = Int64.random(in: 0..<layout.length, using: &random)
            ranges.append(start..<Int64.random(in: start + 1...layout.length, using: &random))
        }
        for range in ranges { #expect(try await read(range, of: media) == whole[Int(range.lowerBound)..<Int(range.upperBound)]) }
        await #expect(throws: LastWaveError.self) { try await media.data(at: layout.length) }
    }

    @Test(arguments: ["flac-cenc", "aac-cenc", "flac-clear", "aac-clear"])
    @MainActor func playerPlaysThroughTheLoader(name: String) async throws {
        let bytes = try Fixture.bytes(name)
        let url = try StubServer.host(.init(data: Data(bytes)))
        let media = StreamedMedia(try Fixture.plan(for: bytes, at: url, encrypted: name.hasSuffix("cenc")), session: StubServer.session)
        try await play(media)
    }

    @Test @MainActor func playerPlaysAProgressiveFile() async throws {
        let url = try StubServer.host(.init(data: Data(try Fixture.bytes("aac-clear"))))
        try await play(StreamedMedia(url, headers: ["X-Test": "yes"], session: StubServer.session))
        #expect(StubServer.site(url)?.headers["X-Test"] == "yes")
    }

    @MainActor private func play(_ media: StreamedMedia) async throws {
        let (asset, loader) = PreparedSong.loaded(media)
        let item = AVPlayerItem(asset: asset)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let meter = SoundMeter()
        item.audioMix = try meter.audioMix(for: track)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        player.play()
        #expect(await eventually { player.currentTime().seconds > 0.3 })
        #expect(abs(item.duration.seconds - 3) < 0.1)
        await player.seek(to: CMTime(value: 2, timescale: 1), toleranceBefore: .zero, toleranceAfter: .zero)
        #expect(player.currentTime().seconds >= 2)
        #expect(await eventually { player.currentTime().seconds > 2.9 })
        #expect(item.error == nil)
        #expect(meter.heard.load(ordering: .relaxed) > 30_000)
        withExtendedLifetime(loader) {}
    }

    enum Source: String, CaseIterable { case flacEncrypted, flacClear, aacEncrypted, aacClear, youTube, withoutIndex, plainFLAC }

    /// How much must arrive over a slow line before a three-minute song plays, and after a jump to its end.
    @Test(arguments: Source.allCases)
    @MainActor func startsAndSeeksWithoutTheWholeSong(source: Source) async throws {
        let bytes: Data, duration: Double
        var ranges: [HybridRange]?
        switch source {
        case .flacEncrypted, .flacClear, .aacEncrypted, .aacClear:
            let name = source.rawValue.hasPrefix("flac") ? "flac" : "aac"
            let song = try LongSong("\(name)-\(source.rawValue.hasSuffix("Clear") ? "clear" : "cenc")")
            (bytes, duration, ranges) = (Data(song.bytes), song.duration, song.ranges)
        case .youTube:
            let song = try LongSong("aac-clear", seconds: 600, hasIndex: true, statesLength: true)
            (bytes, duration) = (Data(song.bytes), song.duration)
        case .withoutIndex:
            let song = try LongSong("flac-clear", seconds: 600)
            (bytes, duration) = (Data(song.bytes), song.duration)
        case .plainFLAC:
            (bytes, duration) = (try noiseFLAC(seconds: 60), 60)
        }
        // The whole song takes eight seconds to arrive.
        let url = try StubServer.host(.init(data: bytes, mimeType: source == .plainFLAC ? "audio/flac" : "audio/mp4", bytesPerSecond: bytes.count / 8))
        let media: StreamedMedia
        if let ranges, let first = ranges.first {
            let encrypted = source.rawValue.hasSuffix("Encrypted")
            let plan = HybridPlan(cdnUrl: url, initRange: HybridRange(start: 0, end: first.start - 1), ranges: ranges, key: encrypted ? Fixture.key : "", ivSize: 8, constantIv: "", encrypted: encrypted)
            media = StreamedMedia(plan, session: StubServer.session)
        } else {
            media = StreamedMedia(url, headers: [:], session: StubServer.session)
        }
        func share() -> Double { Double(StubServer.site(url)?.served ?? 0) / Double(bytes.count) }

        let clock = ContinuousClock(), begin = clock.now
        let (asset, loader) = PreparedSong.loaded(media)
        let item = AVPlayerItem(asset: asset)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let meter = SoundMeter()
        item.audioMix = try meter.audioMix(for: track)
        let player = AVPlayer(playerItem: item)
        player.play()
        #expect(await eventually { item.status == .readyToPlay })
        let ready = (share(), clock.now - begin)
        #expect(await eventually { player.currentTime().seconds > 0.1 })
        print("✔ BUFFER \(source)", clock.now - begin, item.loadedTimeRanges.map { ($0.timeRangeValue.start.seconds, $0.timeRangeValue.end.seconds) })
        let playing = (share(), clock.now - begin)
        #expect(abs(item.duration.seconds - duration) < 0.5)

        let seekBegin = clock.now, target = duration * 0.85
        let heard = meter.heard.load(ordering: .relaxed)
        await player.seek(to: CMTime(seconds: target, preferredTimescale: 44_100), toleranceBefore: .zero, toleranceAfter: .zero)
        #expect(await eventually { player.currentTime().seconds > target + 0.3 })
        let seeked = (share(), clock.now - seekBegin)
        #expect(await eventually { meter.heard.load(ordering: .relaxed) > heard + 5_000 })
        // CI only lets lines with a check mark through.
        print("✔ MEASURED \(source) bytes=\(bytes.count) ready=\(ready) playing=\(playing) seeked=\(seeked) requests=\(StubServer.site(url)?.requests.count ?? 0)")

        print("✔ REQ \(source)", clock.now - seekBegin, share(), (StubServer.site(url)?.requests ?? []).filter { $0.size > 9000 }.map { "\($0.start * 1000 / Int64(bytes.count))+\($0.size / 1000)k" }.joined(separator: " "))
        #expect(ready.0 < 0.3)
        #expect(playing.0 < 0.6)
        // Music in the stretch that was jumped over is never fetched; looking at fragment headers is fine.
        let skipped = Int64(Double(bytes.count) * 0.65)
        #expect(StubServer.site(url)?.requests.contains { $0.size > 8_192 && $0.start <= skipped && $0.end >= skipped } == false)
        #expect(item.error == nil)
        withExtendedLifetime(loader) {}
    }

    private func noiseFLAC(seconds: Int) throws -> Data {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).flac")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVEncoderBitDepthHintKey: 16]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100))
            buffer.frameLength = 44_100
            let channels = try #require(buffer.floatChannelData)
            var random = SeededGenerator(state: 3)
            for channel in 0..<2 {
                for frame in 0..<44_100 { channels[channel][frame] = Float(Int16(truncatingIfNeeded: random.next())) / 131_072 }
            }
            for _ in 0..<seconds { try file.write(from: buffer) }
        }
        return try Data(contentsOf: url)
    }

    @Test func downloadedLongSongIsAnOrdinaryFile() async throws {
        let song = try LongSong("aac-cenc", seconds: 40)
        let url = try StubServer.host(.init(data: Data(song.bytes)))
        let first = try #require(song.ranges.first)
        let plan = HybridPlan(cdnUrl: url, initRange: HybridRange(start: 0, end: first.start - 1), ranges: song.ranges, key: Fixture.key, ivSize: 8, constantIv: "", encrypted: true)
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "song.m4a")
        try await HybridFileWriter(session: StubServer.session).write(plan, to: file) { _ in }
        #expect(abs(try await AVURLAsset(url: file).load(.duration).seconds - song.duration) < 0.1)
        #expect(abs(try await Double(Fixture.samples(of: file).count) / 4 / 44_100 - song.duration) < 0.1)
    }

    @Test func badMomentsAreRetried() async throws {
        let plan = try encrypted("flac", failures: [503, 503])
        #expect(try await StreamedMedia(plan, session: StubServer.session).layout().length > 0)
    }

    @Test func refusalsAreNot() async throws {
        let url = try StubServer.host(.init(data: Data(count: 10), failures: [403]))
        let http = RangeFetcher(url: url, session: StubServer.session)
        await #expect(throws: LastWaveError.http(status: 403)) { try await http.fetch(HybridRange(start: 0, end: 4)) }
        #expect(StubServer.site(url)?.requests.count == 1)
    }

    @Test func serversWithoutRanges() async throws {
        let url = try StubServer.host(.init(data: Data(count: 10), ignoresRanges: true))
        let http = RangeFetcher(url: url, session: StubServer.session)
        await #expect(throws: LastWaveError.self) { try await http.fetch(HybridRange(start: 0, end: 4)) }
        #expect(try await http.fetch(HybridRange(start: 0, end: 99)).total == 10)
    }

    @Test(arguments: [HybridRange(start: 0, end: .max), HybridRange(start: .min, end: 5), HybridRange(start: 9, end: 2), HybridRange(start: -4, end: 4)])
    func absurdRangesThrow(range: HybridRange) async throws {
        var plan = try encrypted("flac")
        plan.ranges[0] = range
        let bad = plan
        await #expect(throws: LastWaveError.self) { try await MediaLayout.hybrid(bad, over: RangeFetcher(url: bad.cdnUrl, session: StubServer.session)) }
        plan = try encrypted("flac")
        plan.initRange = range
        let worse = plan
        await #expect(throws: LastWaveError.self) { try await MediaLayout.hybrid(worse, over: RangeFetcher(url: worse.cdnUrl, session: StubServer.session)) }
    }

    @Test func failedDownloadKeepsTheOldFile() async throws {
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "song.m4a")
        try Data("old".utf8).write(to: file)
        var plan = try encrypted("aac")
        plan.ranges[2].start += 4
        let broken = plan
        await #expect(throws: LastWaveError.self) { try await HybridFileWriter(session: StubServer.session).write(broken, to: file) { _ in } }
        #expect(try String(contentsOf: file, encoding: .utf8) == "old")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()) == ["song.m4a"])
    }

    @Test func cacheStaysWithinItsLimit() async {
        let cache = PieceCache(folder: Fixture.temporaryFolder(), limit: 100)
        for name in ["a", "b"] { await cache.store(Data(count: 40), for: name) }
        #expect(await cache.data(for: "a") != nil)
        await cache.store(Data(count: 40), for: "c")
        #expect(await cache.data(for: "b") == nil)
        #expect(await cache.data(for: "a") != nil)
        #expect(await cache.total == 80)
    }
}
