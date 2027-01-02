import Foundation
import Testing
@testable import LastWave

private struct StubResolver: StreamResolving {
    var answer: @Sendable (Track, Bool) async throws -> StreamSource

    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
        AudioStream(source: try await answer(track, fresh), quality: StreamQuality(codec: .flac, bitDepth: 16), provider: "Test", duration: 200)
    }
}

private struct StubLyrics: LyricsProviding {
    func lyrics(for track: Track) async throws -> Lyrics? {
        Lyrics(lines: [LyricLine(id: 0, text: "Hello", start: 1, end: 2, words: [LyricWord(text: "Hello", start: 1, end: 2)])],
               sync: .word, source: "Test")
    }
    func lyrics(for track: Track, from source: LyricsSource) async throws -> Lyrics? { try await lyrics(for: track) }
    func choose(_ lyrics: Lyrics?, for track: Track) async {}
    func translate(_ lines: [LyricLine], to language: String) async throws -> [LyricLine.ID: String] { [:] }
    func romanize(_ lines: [LyricLine]) async throws -> [LyricLine.ID: String] { [:] }
}

private let flacFile = Data("fLaC".utf8) + Data(repeating: 0, count: 96)

private struct StubWriter: HybridFileWriting {
    func write(_ plan: HybridPlan, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(0.5)
        try (Data([0, 0, 0, 24]) + Data("ftypisom".utf8) + Data(repeating: 0, count: 88)).write(to: destination)
    }
}

@MainActor
struct DownloadManagerTests {
    private let folder = temporaryFolder()
    private let settings: AppSettings
    private nonisolated static let remote = StreamSource.remote(URL(filePath: "/unused"), headers: [:])

    init() throws {
        settings = AppSettings(store: try #require(UserDefaults(suiteName: "downloads-\(UUID().uuidString)")))
    }

    private func makeManager(
        resolve: @escaping @Sendable (Track, Bool) async throws -> StreamSource = { _, _ in DownloadManagerTests.remote },
        transfer: @escaping @Sendable () async throws -> Data = { flacFile },
        artwork: ArtworkLoader? = nil,
        lyrics: (any LyricsProviding)? = nil
    ) -> DownloadManager {
        DownloadManager(
            resolver: StubResolver(answer: resolve),
            writer: StubWriter(),
            settings: settings,
            lyrics: lyrics,
            artwork: artwork,
            folder: folder,
            transfer: MediaTransfer { _, _, destination, _, _ in try await transfer().write(to: destination) },
            retryDelay: .zero,
            watchesNetwork: false
        )
    }

    private func track(_ id: String) -> Track { stubTrack("Song \(id)", by: "Artist", id: id) }

    private func isDone(_ manager: DownloadManager, _ id: String) -> Bool {
        if case .done = manager.state(for: id) { true } else { false }
    }

    @Test func twoAtATimeUntilAllAreDone() async {
        let count = Mutex((now: 0, most: 0))
        let manager = makeManager(transfer: {
            count.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            try await Task.sleep(for: .milliseconds(20))
            count.withLock { $0.now -= 1 }
            return flacFile
        })
        manager.download(["a", "b", "c", "d", "e"].map(track))
        #expect(await becomesTrue { manager.totalBytes == 500 })
        #expect(count.withLock { $0.most } == 2)
        #expect(manager.localStream(for: "a")?.provider == "Test")
    }

    @Test func aHybridPlanGoesThroughTheWriter() async throws {
        let range = HybridRange(start: 0, end: 1)
        let plan = HybridPlan(
            cdnUrl: URL(filePath: "/unused"), initRange: range, ranges: [range], key: "", ivSize: 16, constantIv: "", encrypted: false
        )
        let manager = makeManager(resolve: { _, _ in .hybrid(plan) })
        manager.download([track("a")])
        #expect(await becomesTrue { isDone(manager, "a") })
        guard case .file(let url) = manager.localStream(for: "a")?.source else { Issue.record("no file"); return }
        #expect(url.pathExtension == "m4a")
    }

    @Test func failuresAreRetriedWithAFreshStreamThenReported() async throws {
        let asked = Mutex<[Bool]>([])
        let works = Mutex(false)
        let manager = makeManager(
            resolve: { _, fresh in asked.withLock { $0.append(fresh) }; return Self.remote },
            transfer: { works.withLock { $0 } ? flacFile : Data("<html>Sorry</html>".utf8) }
        )
        manager.download([track("a")])
        #expect(await becomesTrue { manager.state(for: "a") == .failed("The server sent a file that can't be played.") })
        #expect(asked.withLock { $0 } == [false, true, true])
        #expect(manager.localStream(for: "a") == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Songs").path).isEmpty)

        works.withLock { $0 = true }
        manager.download([track("a")])
        #expect(await becomesTrue { isDone(manager, "a") })
    }

    @Test func songsNobodyHasAreNotRetried() async {
        let calls = Mutex(0)
        let manager = makeManager(resolve: { _, _ in
            calls.withLock { $0 += 1 }
            throw LastWaveError.unplayable("Nothing found")
        })
        manager.download([track("a")])
        #expect(await becomesTrue { manager.state(for: "a") == .failed("Nothing found") })
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func cellularIsUsedOnlyWhenAllowed() async {
        let manager = makeManager()
        manager.connectionChanged(isOnline: true, isCellular: true)
        manager.download([track("a")])
        #expect(manager.state(for: "a") == .queued)
        settings.downloadsOnCellular = true
        #expect(await becomesTrue { isDone(manager, "a") })
    }

    @Test func losingTheConnectionPutsARunningSongBackInTheQueue() async {
        let manager = makeManager(transfer: {
            try await Task.sleep(for: .seconds(20))
            return flacFile
        })
        manager.download([track("a")])
        #expect(manager.state(for: "a") == .downloading(0))
        manager.connectionChanged(isOnline: false, isCellular: false)
        #expect(manager.state(for: "a") == .queued)
    }

    @Test func aRelaunchKeepsFinishedSongsWhoseFileIsThere() async throws {
        let first = makeManager()
        first.download([track("a"), track("b")])
        #expect(await becomesTrue { isDone(first, "a") && isDone(first, "b") })
        await first.finishSaving()
        guard case .file(let url) = first.localStream(for: "a")?.source else { Issue.record("no file"); return }
        try FileManager.default.removeItem(at: url)

        let second = makeManager()
        #expect(second.items.map(\.id) == ["b"])
        #expect(second.state(for: "b") == .done(bytes: 100))
        #expect(second.localStream(for: "b")?.quality.codec == .flac)
        #expect(second.localStream(for: "b")?.duration == 200)
        second.remove("b")
        await second.finishSaving()
        #expect(makeManager().items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Songs").path).isEmpty)
    }

    @Test func aRemovedDownloadLeavesNothingBehind() async throws {
        let manager = makeManager(transfer: {
            try? await Task.sleep(for: .milliseconds(50))
            return flacFile
        })
        manager.download([track("a")])
        manager.remove("a")
        try await Task.sleep(for: .milliseconds(200))
        #expect(manager.items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Songs").path).isEmpty)
    }
    @Test func artworkComesWithTheDownloadAndLeavesWithIt() async throws {
        let cover = try #require(URL(string: "https://example.com/cover.jpg"))
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII="))
        let fetches = Mutex(0)
        let loader = ArtworkLoader(folder: temporaryFolder()) { _, _ in
            fetches.withLock { $0 += 1 }
            return png
        }
        let manager = makeManager(artwork: loader)
        var song = track("a")
        song.artworkURL = cover
        manager.download([song])
        #expect(await becomesTrue { isDone(manager, "a") && loader.hasOfflineArtwork(for: cover) })
        // Read back from disk at a new size, without fetching again.
        #expect(await loader.image(for: cover, side: 48) != nil)
        #expect(fetches.withLock { $0 } == 1)
        manager.remove("a")
        #expect(!loader.hasOfflineArtwork(for: cover))
    }

    @Test func enhancedLRCComeWithTheDownloadAndLeavesWithIt() async throws {
        let manager = makeManager(lyrics: StubLyrics())
        manager.download([track("a")])
        let lyricsFolder = folder.appending(path: "Lyrics")
        #expect(await becomesTrue {
            isDone(manager, "a")
                && ((try? FileManager.default.contentsOfDirectory(atPath: lyricsFolder.path)) ?? []).count == 1
        })
        let file = try #require(FileManager.default.contentsOfDirectory(at: lyricsFolder, includingPropertiesForKeys: nil).first)
        #expect(file.pathExtension == "lrc")
        #expect(try String(contentsOf: file, encoding: .utf8).contains("[00:01.00]<00:01.00>Hello"))
        manager.remove("a")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: lyricsFolder.path)) ?? []).isEmpty)
    }
}

struct MediaTransferTests {
    private static let media = (0..<25).map { String($0 % 10) }.joined()

    private func download(changing length: Int = 25) async throws -> String {
        let server = ServiceStub { request in
            let parts = (request.value(forHTTPHeaderField: "Range") ?? "").dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }
            let start = try #require(parts.first), end = min(try #require(parts.last), 24)
            let piece = String(Self.media.dropFirst(start).prefix(end - start + 1))
            return .init(status: 206, body: piece, headers: ["Content-Range": "bytes \(start)-\(end)/\(start == 0 ? 25 : length)"])
        }
        let file = temporaryFolder()
        let url = try #require(URL(string: "https://r1.googlevideo.com/videoplayback"))
        try await MediaTransfer.inRanges(URLRequest(url: url), to: file, size: 10, progress: { _ in }, fetch: server.fetch)
        #expect(server.requests(to: "/").map { $0.value(forHTTPHeaderField: "Range") } == ["bytes=0-9", "bytes=10-19", "bytes=20-24"])
        return try String(contentsOf: file, encoding: .utf8)
    }

    @Test func rangesAreJoinedInOrder() async throws {
        #expect(try await download() == Self.media)
    }

    @Test func aFileThatChangesHalfwayIsRefused() async {
        await #expect(throws: LastWaveError.self) { try await download(changing: 30) }
    }

    @Test(arguments: [
        ([0x66, 0x4C, 0x61, 0x43], "flac"), ([0x49, 0x44, 0x33, 0x04], "mp3"), ([0xFF, 0xFB, 0x90, 0], "mp3"), ([0xFF, 0xF1, 0x50, 0], "aac"),
        ([0x4F, 0x67, 0x67, 0x53], nil), ([0x3C, 0x68, 0x74, 0x6D], nil),
    ] as [([UInt8], String?)])
    func kindsAreReadFromTheFirstBytes(head: [UInt8], expected: String?) throws {
        let file = temporaryFolder()
        try Data(head + [UInt8](repeating: 0, count: 20)).write(to: file)
        #expect(MediaTransfer.fileExtension(of: file) == expected)
    }
}
