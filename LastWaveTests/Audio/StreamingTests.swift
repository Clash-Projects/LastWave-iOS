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
        #expect(try soundData(written) == soundData(Fixture.bytes("\(name)-clear")))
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
        let control = EqualizerControl()
        control.set(EqualizerSettings(), trackGain: -6)
        item.audioMix = try #require(control.audioMix(for: track))
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        player.play()
        #expect(await eventually { player.currentTime().seconds > 0.3 })
        #expect(abs(item.duration.seconds - 3) < 0.1)
        await player.seek(to: CMTime(value: 2, timescale: 1), toleranceBefore: .zero, toleranceAfter: .zero)
        #expect(player.currentTime().seconds >= 2)
        #expect(await eventually { player.currentTime().seconds > 2.9 })
        #expect(item.error == nil)
        withExtendedLifetime(loader) {}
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
