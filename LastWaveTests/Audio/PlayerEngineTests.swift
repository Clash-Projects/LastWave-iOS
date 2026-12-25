import AVFoundation
import Observation
import Testing
import UIKit
@testable import LastWave

private struct FakeResolver: StreamResolving {
    struct Call: Equatable { var id: String, fresh: Bool }
    final class Log: Sendable { let calls = Mutex<[Call]>([]) }

    let log = Log()
    var answer: @Sendable (Track, Bool) async throws -> URL = { _, _ in try Fixture.url("aac-clear") }

    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
        log.calls.withLock { $0.append(Call(id: track.id, fresh: fresh)) }
        return AudioStream(source: .file(try await answer(track, fresh)), quality: StreamQuality(codec: .aac), provider: track.id)
    }

    var calls: [Call] { log.calls.withLock { $0 } }
}

private struct FakeCatalog: MusicCatalog {
    var radio: [Track] = []
    func home(continuation: String?) async throws -> HomePage { HomePage(shelves: []) }
    func search(_ query: String, scope: SearchScope) async throws -> SearchResults { SearchResults() }
    func suggestions(for query: String) async throws -> [String] { [] }
    func album(id: String) async throws -> AlbumDetail { throw LastWaveError.notFound(id) }
    func artist(id: String) async throws -> ArtistDetail { throw LastWaveError.notFound(id) }
    func playlist(id: String) async throws -> PlaylistDetail { throw LastWaveError.notFound(id) }
    func radio(for track: Track) async throws -> [Track] { radio }
}

@MainActor
private final class FakeObserver: PlayObserving {
    var started: [String] = []
    var counted: [Listen] = []
    func songStarted(_ track: Track) { started.append(track.id) }
    func songCounted(_ listen: Listen) { counted.append(listen) }
}

@MainActor @Observable
private final class FakePodcasts: PodcastStoring {
    var followed: [PodcastShow] = []
    var progress: [Track.ID: EpisodeProgress] = [:]
    func setFollowed(_ show: PodcastShow, _ followed: Bool) {}
    func record(_ position: TimeInterval, of duration: TimeInterval, in track: Track) {}
}

private func tracks(_ names: String...) -> [Track] {
    names.map { Track(id: $0, title: $0, artists: [ArtistRef(name: "Tester")], duration: 3) }
}

@Suite(.serialized) @MainActor
struct PlayerEngineTests {
    private let library = DemoLibrary()
    private let folder = Fixture.temporaryFolder()

    private func makeEngine(_ resolver: FakeResolver, backup: FakeResolver? = nil, radio: [Track] = [], transition: SongTransition = .gapless, covers: CoverStore? = nil) throws -> PlayerEngine {
        let settings = AppSettings(store: try #require(UserDefaults(suiteName: UUID().uuidString)))
        settings.autoplay = !radio.isEmpty
        settings.transition = transition
        return PlayerEngine(
            resolver: resolver, backup: backup, catalog: FakeCatalog(radio: radio), library: library, downloads: DemoDownloads(), settings: settings,
            covers: covers, folder: folder
        )
    }

    @Test func theSongAndTheOneAfterItGetTheirBetterCovers() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cover = folder.appending(path: "1200x1200bb.png")
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        try #require(picture.pngData()).write(to: cover)
        let small = cover.absoluteString.replacingOccurrences(of: "1200x1200bb", with: "100x100bb")
        let hits = ["First", "Second", "Third"].map { #"{"trackName":"\#($0)","artistName":"Tester","trackTimeMillis":3000,"artworkUrl100":"\#(small)"}"# }
        let apple = ServiceStub { _ in .init(body: #"{"results":[\#(hits.joined(separator: ","))]}"#) }
        let covers = CoverStore(finder: CoverFinder(catalog: FakeCatalog(), fetch: apple.fetch), file: folder.appending(path: "covers.json"))
        let engine = try makeEngine(FakeResolver(), covers: covers)

        engine.play(tracks("First", "Second", "Third"), startingAt: 0)
        engine.pause()
        #expect(await becomesTrue { engine.queue.prefix(2).allSatisfy { $0.track.artworkURL == cover } })
        #expect(engine.queue.last?.track.artworkURL == nil)
        #expect(apple.requests(to: "search").count == 2)

        // Known by now, so the picture is right from the start.
        engine.play(tracks("First"), startingAt: 0)
        #expect(engine.current?.artworkURL == cover)
        engine.pause()
    }

    @Test func episodesGoOnWhereTheyStoppedAndEndWithoutRadio() async throws {
        var episode = try #require(tracks("episode").first)
        episode.podcast = PodcastRef(title: "Show")
        let podcasts = FakePodcasts()
        podcasts.progress["episode"] = EpisodeProgress(track: episode, position: 1.5, duration: 3, date: .now)
        let settings = AppSettings(store: try #require(UserDefaults(suiteName: UUID().uuidString)))
        settings.autoplay = true
        let engine = PlayerEngine(
            resolver: FakeResolver(), catalog: FakeCatalog(radio: tracks("radio")), library: library, downloads: DemoDownloads(), settings: settings,
            podcasts: podcasts, folder: folder
        )
        let before = library.history.count
        engine.play([episode], startingAt: 0)
        #expect(await eventually { engine.isPlaying })
        #expect(engine.position >= 1.4)
        #expect(await eventually { !engine.isPlaying })
        #expect(engine.queue.count == 1)
        #expect(library.history.count == before)
    }

    @Test func runsOnToThePreloadedSongAndRecordsIt() async throws {
        let resolver = FakeResolver()
        let engine = try makeEngine(resolver)
        let before = library.history.count
        let observer = FakeObserver()
        engine.observer = observer
        engine.play(tracks("a", "b"), startingAt: 0)
        #expect(await eventually { engine.position > 0.1 && resolver.calls.count == 2 })
        #expect(engine.state == .playing)
        #expect(engine.streamProvider == "a")
        engine.seek(to: 2.6)
        #expect(await eventually { engine.currentIndex == 1 && engine.isPlaying })
        #expect(engine.streamProvider == "b")
        // Half of a 3 s song; "a" was mostly skipped, so only "b" counts, and only once.
        #expect(await eventually { engine.position > 2.4 })
        #expect(library.history.count == before + 1)
        #expect(library.history.first?.track.id == "b")
        #expect(observer.started == ["a", "b"])
        #expect(observer.counted.isEmpty)
        #expect(await eventually { engine.state == .paused })
        #expect(engine.position == 0)
        #expect(resolver.calls == [.init(id: "a", fresh: false), .init(id: "b", fresh: false)])
    }

    @Test func lateAnswerNeverStartsTheWrongSong() async throws {
        let engine = try makeEngine(FakeResolver { track, _ in
            // Ignores cancellation, as a careless resolver would.
            if track.id != "fast" { await Task.detached { try? await Task.sleep(for: .milliseconds(500)) }.value }
            return try Fixture.url("aac-clear")
        })
        engine.play(tracks("slow", "slower", "fast"), startingAt: 0)
        engine.next()
        engine.next()
        #expect(await eventually { engine.isPlaying })
        try await Task.sleep(for: .milliseconds(800))
        #expect(engine.current?.id == "fast")
        #expect(engine.streamProvider == "fast")
        #expect(engine.isPlaying)
    }

    @Test func deadStreamIsResolvedAgainAtTheSamePlace() async throws {
        let resolver = FakeResolver { _, fresh in try fresh ? Fixture.url("flac-clear") : URL(filePath: "/missing.mp4") }
        let engine = try makeEngine(resolver)
        engine.play(tracks("a"), startingAt: 0)
        engine.seek(to: 1.5)
        #expect(await eventually { engine.isPlaying })
        #expect(engine.livePosition(at: .now) >= 1.4)
        #expect(resolver.calls == [.init(id: "a", fresh: false), .init(id: "a", fresh: true)])
    }

    @Test func aFileThatNeverPlaysComesFromTheBackup() async throws {
        let resolver = FakeResolver { _, _ in URL(filePath: "/missing.mp4") }, backup = FakeResolver()
        let engine = try makeEngine(resolver, backup: backup)
        engine.play(tracks("a"), startingAt: 0)
        #expect(await eventually { engine.isPlaying })
        #expect(resolver.calls.map(\.fresh) == [false, true] && backup.calls.map(\.fresh) == [true])
    }

    @Test func aBrokenBackupIsTriedOnce() async throws {
        let broken: @Sendable (Track, Bool) async throws -> URL = { _, _ in URL(filePath: "/missing.mp4") }
        let resolver = FakeResolver(answer: broken), backup = FakeResolver(answer: broken)
        let engine = try makeEngine(resolver, backup: backup)
        engine.play(tracks("a"), startingAt: 0)
        #expect(await eventually { if case .failed = engine.state { true } else { false } })
        #expect(resolver.calls.count == 2 && backup.calls.count == 1)
    }

    @Test func givesUpAfterThreeSongs() async throws {
        let resolver = FakeResolver { _, _ in throw LastWaveError.unplayable("Nothing here.") }
        let engine = try makeEngine(resolver)
        engine.play(tracks("a", "b", "c", "d"), startingAt: 0)
        #expect(await eventually { engine.state == .failed("Nothing here.") })
        #expect(await eventually { engine.currentIndex == 2 && engine.state == .failed("Nothing here.") })
        try await Task.sleep(for: .milliseconds(2_500))
        #expect(engine.currentIndex == 2)
        #expect(resolver.calls.map(\.id) == ["a", "a", "b", "b", "c", "c"])
    }

    @Test func trustsTheRightDuration() throws {
        func duration(exact: TimeInterval?, track: TimeInterval?, item: TimeInterval) -> TimeInterval {
            let stream = AudioStream(source: .file(URL(filePath: "/a")), quality: StreamQuality(codec: .aac), provider: "", duration: exact)
            var song = Track(id: "a", title: "a", artists: [])
            song.duration = track
            return PlayerEngine.duration(of: stream, track: song, item: item)
        }
        #expect(duration(exact: 200.4, track: 200, item: 400.8) == 200.4)
        #expect(duration(exact: nil, track: 200, item: 400.8) == 200)
        #expect(duration(exact: nil, track: 200, item: 203.7) == 203.7)
        #expect(duration(exact: nil, track: nil, item: 203.7) == 203.7)
        #expect(duration(exact: nil, track: 200, item: .nan) == 200)
    }

    @Test func editsKeepTheNextSongRight() async throws {
        let engine = try makeEngine(FakeResolver())
        engine.play(tracks("a", "b", "c"), startingAt: 0)
        #expect(await eventually { engine.position > 0.1 })
        engine.moveQueue(fromOffsets: IndexSet(integer: 2), toOffset: 1)
        engine.playNext(tracks("x"))
        engine.removeFromQueue(engine.queue[2].id)
        #expect(engine.queue.map(\.track.id) == ["a", "x", "b"])
        engine.seek(to: 2.5)
        #expect(await eventually { engine.streamProvider == "x" && engine.isPlaying })
        engine.next()
        #expect(await eventually { engine.streamProvider == "b" && engine.isPlaying })
        engine.removeFromQueue(engine.queue[2].id)
        #expect(engine.current?.id == "x")
        #expect(engine.state == .paused)
    }

    @Test(arguments: [SongTransition.crossfade, .automix])
    func mixesSongsAndCarriesOn(transition: SongTransition) async throws {
        let resolver = FakeResolver()
        let engine = try makeEngine(resolver, transition: transition)
        engine.play(tracks("a", "b", "c"), startingAt: 0)
        var last = 0.0
        // A third of three seconds, so the second song is there before the first has ended.
        #expect(await eventually {
            if engine.currentIndex == 0 { last = engine.position }
            return engine.currentIndex == 1
        })
        #expect(last > 0.9 && last < 2.4)
        #expect(engine.lastMix?.isAutomatic == (transition == .automix) && engine.lastMix?.old.id == "a" && engine.lastMix?.new.id == "b")
        #expect(await eventually { engine.position > 0.5 && engine.isPlaying })
        #expect(engine.streamProvider == "b")
        #expect(await eventually { engine.currentIndex == 2 && engine.position > 1 && engine.isPlaying })
        #expect(await eventually { engine.state == .paused })
        #expect(resolver.calls.map(\.id) == ["a", "b", "c"])
    }

    @Test func aMixCanBeInterrupted() async throws {
        let engine = try makeEngine(FakeResolver(), transition: .crossfade)
        engine.play(tracks("a", "b", "c"), startingAt: 0)
        #expect(await eventually { engine.currentIndex == 1 })
        engine.pause()
        let place = engine.position
        try await Task.sleep(for: .milliseconds(600))
        #expect(engine.state == .paused)
        #expect(engine.position == place)
        engine.resume()
        #expect(await eventually { engine.isPlaying && engine.position > place + 0.2 })
        engine.next()
        #expect(engine.currentIndex == 2)
        #expect(await eventually { engine.streamProvider == "c" && engine.isPlaying })
        engine.previous()
        #expect(await eventually { engine.streamProvider == "b" && engine.isPlaying })
    }

    @Test func repeatsOneSong() async throws {
        let engine = try makeEngine(FakeResolver())
        let observer = FakeObserver()
        engine.observer = observer
        engine.play(tracks("a", "b"), startingAt: 0)
        engine.setRepeatMode(.one)
        #expect(await eventually { engine.position > 0.1 })
        engine.seek(to: 2.6)
        #expect(await eventually { engine.position > 2.5 })
        #expect(await eventually { engine.position < 1 && engine.isPlaying })
        #expect(engine.currentIndex == 0)
        #expect(await eventually { observer.started == ["a", "a"] })
    }

    @Test func sleepsAtTheEndOfTheSong() async throws {
        let engine = try makeEngine(FakeResolver())
        engine.play(tracks("a", "b"), startingAt: 0)
        #expect(await eventually { engine.position > 0.1 })
        engine.setSleepTimer(.endOfTrack)
        engine.seek(to: 2.5)
        #expect(await eventually { engine.state == .paused })
        #expect(engine.currentIndex == 1)
        #expect(engine.position == 0)
        #expect(engine.sleepTimer == nil)
        engine.resume()
        #expect(await eventually { engine.isPlaying })
        engine.setSleepTimer(.at(.now + 0.2))
        #expect(await eventually { engine.state == .paused })
    }

    @Test func autoplayAddsNewSongsOnly() async throws {
        let engine = try makeEngine(FakeResolver(), radio: tracks("a", "r", "r", "s"))
        engine.play(tracks("a"), startingAt: 0)
        #expect(await eventually { engine.queue.count == 3 })
        #expect(engine.queue.map(\.track.id) == ["a", "r", "s"])
        #expect(engine.queue.map(\.isFromAutoplay) == [false, true, true])
        engine.moveQueue(fromOffsets: IndexSet(integer: 2), toOffset: 1)
        #expect(engine.queue.map(\.isFromAutoplay) == [false, true, true])
    }

    @Test func comesBackPausedAfterARelaunch() async throws {
        let first = try makeEngine(FakeResolver())
        first.play(tracks("a", "b", "c"), startingAt: 1)
        first.setShuffled(true)
        first.setRepeatMode(.all)
        #expect(await eventually { first.position > 0.1 })
        first.seek(to: 1.2)
        first.pause()
        try await Task.sleep(for: .milliseconds(600))

        let resolver = FakeResolver()
        let second = try makeEngine(resolver)
        #expect(second.queue == first.queue)
        #expect(second.current?.id == "b")
        #expect(second.isShuffled)
        #expect(second.repeatMode == .all)
        #expect(second.state == .paused)
        #expect(abs(second.position - 1.2) < 0.1)
        #expect(resolver.calls.isEmpty)
        second.resume()
        #expect(await eventually { second.isPlaying })
        #expect(second.livePosition(at: .now) >= 1.1)
        second.pause()
    }
}

@MainActor
struct PlayProgressTests {
    private let library = DemoLibrary()
    private let observer = FakeObserver()
    private let start = Date(timeIntervalSince1970: 1_000)

    /// Plays in half-second steps from `position` on.
    private func play(_ progress: inout PlayProgress, from position: Double = 0, seconds: Double, of duration: Double, rate: Double = 1) {
        for step in 0..<Int(seconds * 2) {
            let time = Double(step) / 2
            progress.advance(
                tracks("a")[0], from: position + time * rate, to: position + (time + 0.5) * rate, elapsed: 0.5, duration: duration,
                now: start + time, library: library, observer: observer
            )
        }
    }

    @Test func countsOnceWithTheTimeItStarted() {
        var progress = PlayProgress()
        let before = library.history.count
        play(&progress, seconds: 99, of: 200)
        #expect(observer.counted.isEmpty)
        #expect(library.history.count == before + 1)
        play(&progress, from: 99, seconds: 101, of: 200)
        #expect(observer.counted.count == 1)
        #expect(observer.counted.first?.startedAt == start)
        #expect(observer.counted.first?.duration == 200)
        #expect(observer.started == ["a"])
        #expect(library.history.count == before + 1)

        // Repeat-one makes a new play of it.
        var again = PlayProgress()
        play(&again, seconds: 100, of: 200)
        #expect(observer.counted.count == 2)
        #expect(observer.started == ["a", "a"])
    }

    @Test func longSongsNeedFourMinutes() {
        var progress = PlayProgress()
        play(&progress, seconds: 239, of: 1_800)
        #expect(observer.counted.isEmpty)
        play(&progress, from: 239, seconds: 1, of: 1_800)
        #expect(observer.counted.count == 1)
    }

    @Test func shortSongsNeverCount() {
        var progress = PlayProgress()
        play(&progress, seconds: 30, of: 30)
        #expect(observer.counted.isEmpty)
        #expect(observer.started == ["a"])
    }

    @Test func jumpsAndLoadingAreNotListening() {
        var progress = PlayProgress()
        func step(from old: Double, to new: Double, elapsed: Double) {
            progress.advance(tracks("a")[0], from: old, to: new, elapsed: elapsed, duration: 200, library: library, observer: nil)
        }
        step(from: 1, to: 150, elapsed: 0.5)
        step(from: 150, to: 10, elapsed: 0.5)
        #expect(progress.heard == 0)
        step(from: 10, to: 10.1, elapsed: 8)
        #expect(abs(progress.heard - 0.1) < 0.001)
        step(from: 11, to: 12, elapsed: 0.5)
        #expect(abs(progress.heard - 0.6) < 0.001)
    }
}
