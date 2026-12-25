import AVFoundation
import Foundation
import Testing
@testable import LastWave

/// Asks the real services. CI runs these in a step of their own, with LIVE set.
let isLive = ProcessInfo.processInfo.environment["LIVE"] != nil

private func report(_ text: String) { print("LIVE \(text)") }

private func describe(_ stream: AudioStream) -> String {
    let way = switch stream.source {
    case .file: "file"
    case .remote(let url, _): url.query()?.contains("pot=") == true ? "address with token" : "address"
    case .hls: "HLS"
    case .hybrid: "hybrid"
    case .sabr(let plan): plan.token == nil ? "SABR" : "SABR with token"
    }
    return "\(stream.quality.codec) \((stream.quality.bitrate ?? 0) / 1_000) kbps, \(way)"
}

/// Plays the start and a place far into the song, and listens whether there is any sound.
@MainActor
func listen(to source: StreamSource, at place: Double = 100, canTap: Bool = true) async throws {
    let (asset, loader) = PreparedSong.asset(for: source)
    let item = AVPlayerItem(asset: asset)
    let meter = SoundMeter()
    if canTap, let track = try await asset.loadTracks(withMediaType: .audio).first { item.audioMix = try meter.audioMix(for: track) }
    let player = AVPlayer(playerItem: item)
    func problem(_ other: String) -> Comment { "\(hidingAddresses(in: item.error.map(String.init(describing:)) ?? other))" }
    player.play()
    #expect(await eventually(within: 20) { player.currentTime().seconds > 1 }, problem("never started"))
    await player.seek(to: CMTime(seconds: place, preferredTimescale: 1_000), toleranceBefore: .zero, toleranceAfter: .zero)
    let before = meter.heard.withLock { $0 }
    #expect(await eventually(within: 20) { player.currentTime().seconds > place + 1 }, problem("stopped after the jump"))
    if case .hls = source {} else if canTap { #expect(meter.heard.withLock { $0 } > before + 10_000) }
    player.pause()
    withExtendedLifetime(loader) {}
}

@Suite(.enabled(if: isLive), .serialized, .timeLimit(.minutes(4))) @MainActor
struct LiveYouTubeTests {
    private static let song = "dQw4w9WgXcQ"
    /// YouTube cuts this one off after a minute for web players without a token.
    private static let guarded = "_JZom_gVfuw"
    private static let resolver = YouTubeStreamResolver(token: { await YouTubeAttestation.shared.token(for: $0, visitor: $1, isAccepted: $2) })

    @Test(arguments: YouTubeStreamResolver.clients.map(\.id))
    func everyPlayerGivesASongThatPlays(id: String) async throws {
        let client = try #require(YouTubeStreamResolver.clients.first { $0.id == id })
        var reasons: [String] = []
        // Some players only have some songs.
        for song in [Self.song, "kJQP7kiw5Fk", "XqZsoesa55w", "fJ9rUzIMcZQ"] {
            do {
                guard let stream = try await Self.resolver.ask(client, for: song) else {
                    reasons.append("nothing that works")
                    continue
                }
                report("\(id) \(song): \(describe(stream))")
                try await listen(to: stream.source, at: 60)
                return
            } catch { reasons.append("\(error)") }
        }
        Issue.record("\(id): \(reasons)")
    }

    @Test func aSongThatWebPlayersCutOffPlays() async throws {
        let stream = try await Self.resolver.stream(for: Track(id: Self.guarded, title: "", artists: []), quality: .high, fresh: false)
        report("guarded song: \(describe(stream))")
        try await listen(to: stream.source)
    }

    /// YouTube believes only some of WebKit's proofs, so whether one of the five tries works is reported and not required.
    @Test func webKitMakesTokens() async throws {
        let made = Mutex(0)
        let visitor = try #require(await InnerTube.shared.player().visitor)
        _ = await YouTubeAttestation().token(for: Self.guarded, visitor: visitor) { token in
            made.withLock { $0 += token.count > 80 ? 1 : 0 }
            return false
        }
        #expect(made.withLock { $0 } == 5)
        if let stream = try await Self.resolver.ask(YouTubeStreamResolver.music, for: Self.guarded) {
            report("guarded song through the web player: \(describe(stream))")
            try await listen(to: stream.source)
        } else {
            report("guarded song through the web player: no token was accepted")
        }
    }

    @Test(arguments: ["VISIONOS_1_02", "MWEB"])
    func sabrPlaysAndJumps(id: String) async throws {
        let client = try #require(YouTubeStreamResolver.clients.first { $0.id == id })
        if client.isWeb {
            // This one offers nothing else.
            let stream = try #require(try await Self.resolver.ask(client, for: Self.song))
            guard case .sabr = stream.source else { Issue.record("came as \(describe(stream))"); return }
            try await listen(to: stream.source)
        } else {
            let fields: InnerTube.Fields = ["videoId": Self.song, "contentCheckOk": true, "racyCheckOk": true]
            let answer = JSONNode(try await InnerTube.shared.post("player", fields, as: client, visitor: await InnerTube.shared.newVisitor()))
            let (plan, _) = try #require(YouTubeStreamResolver.sabrPlan(in: answer, client: client, isSmall: false))
            try await listen(to: .sabr(plan))
        }
    }

    @Test func opusComesWhole() async throws {
        let stream = try await Self.resolver.stream(for: Track(id: Self.song, title: "", artists: []), quality: .hiRes, fresh: false)
        report("best: \(describe(stream))")
        #expect(stream.quality.codec == .opus)
        let clock = ContinuousClock(), begin = clock.now
        guard case .remote(let url, let headers) = stream.source else { Issue.record("came as \(describe(stream))"); return }
        let layout = try await StreamedMedia(url, headers: headers).layout()
        report("Opus ready after \(clock.now - begin), \(layout.length) bytes")
        try await listen(to: stream.source, at: 150)
    }

    @Test func unseenVisitorsCanPlay() async throws {
        // The headset player refuses about one in seven of them.
        var accepted = 0
        for _ in 0..<6 {
            let visitor = try #require(await InnerTube.shared.newVisitor())
            let fields: InnerTube.Fields = ["videoId": Self.song, "contentCheckOk": true, "racyCheckOk": true]
            let data = try? await InnerTube.shared.post("player", fields, as: YouTubeStreamResolver.clients[0], visitor: visitor)
            if let data, JSONNode(data)["playabilityStatus", "status"].string == "OK" { accepted += 1 }
        }
        report("\(accepted) of 6 new visitors accepted")
        #expect(accepted >= 2)
    }

    @Test func theEnginePlaysAQueueAndGoesOnWithRadio() async throws {
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = AppSettings(store: try #require(UserDefaults(suiteName: UUID().uuidString)))
        settings.autoplay = true
        let catalog = YouTubeCatalog()
        let engine = PlayerEngine(
            resolver: FallbackStreamResolver(sources: [Self.resolver]), catalog: catalog, library: DemoLibrary(), downloads: DemoDownloads(),
            settings: settings, folder: folder
        )
        let songs = try await catalog.search("daft punk get lucky", scope: .songs).tracks.prefix(2)
        try #require(songs.count == 2)
        engine.play(Array(songs), startingAt: 0)
        #expect(await eventually(within: 30) { engine.isPlaying && engine.position > 2 })
        report("engine: \(engine.streamQuality.map { "\($0.codec)" } ?? "nothing"), \(Int(engine.duration)) s")
        engine.seek(to: 120)
        #expect(await eventually(within: 20) { engine.position > 122 })
        engine.next()
        #expect(await eventually(within: 30) { engine.currentIndex == 1 && engine.isPlaying && engine.position > 1 && engine.position < 60 })
        #expect(await eventually(within: 20) { engine.queue.count > 2 })
        engine.pause()
    }

    @Test func downloadsBecomeFilesThatPlay() async throws {
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = YouTubeStreamResolver.clients[1]
        let fields: InnerTube.Fields = ["videoId": Self.song, "contentCheckOk": true, "racyCheckOk": true]
        let answer = JSONNode(try await InnerTube.shared.post("player", fields, as: client, visitor: await InnerTube.shared.newVisitor()))
        let (plan, _) = try #require(YouTubeStreamResolver.sabrPlan(in: answer, client: client, isSmall: true))
        let file = folder.appending(path: "song.m4a")
        try await HybridFileWriter().write(plan, to: file) { _ in }
        #expect(abs(try await AVURLAsset(url: file).load(.duration).seconds - 213) < 2)
    }
}

@Suite(.enabled(if: isLive), .serialized, .timeLimit(.minutes(2)))
struct LiveServiceTests {
    private let catalog = YouTubeCatalog()

    @Test func homeAndItsSecondPage() async throws {
        let home = try await catalog.home(continuation: nil)
        #expect(home.shelves.count > 1)
        if let next = home.continuation { #expect(try await catalog.home(continuation: next).shelves.isEmpty == false) }
    }

    @Test func searchAndWhatItLeadsTo() async throws {
        #expect(try await catalog.suggestions(for: "daft pu").isEmpty == false)
        #expect(try await catalog.search("daft punk", scope: .all).isEmpty == false)
        let track = try #require(try await catalog.search("daft punk one more time", scope: .songs).tracks.first)
        #expect(track.duration ?? 0 > 60)
        #expect(try await catalog.radio(for: track).count > 5)
        let album = try #require(try await catalog.search("daft punk discovery", scope: .albums).albums.first)
        #expect(try await catalog.album(id: album.id).tracks.count > 3)
        let artist = try #require(try await catalog.search("daft punk", scope: .artists).artists.first)
        #expect(try await catalog.artist(id: artist.id).topTracks.isEmpty == false)
        let playlist = try #require(try await catalog.search("daft punk", scope: .playlists).playlists.first)
        #expect(try await catalog.playlist(id: playlist.id).tracks.isEmpty == false)
    }

    @Test func podcasts() async throws {
        #expect(try await catalog.podcastShelves().isEmpty == false)
        let show = try #require(try await catalog.searchPodcasts("history").shows.first)
        #expect(try await catalog.podcast(show).episodes.episodes.isEmpty == false)
    }

    @Test func musicVideo() async throws {
        let finder = MusicVideoFinder(catalog: catalog, resolver: YouTubeStreamResolver())
        let track = try #require(try await catalog.search("rick astley never gonna give you up", scope: .songs).tracks.first)
        #expect(try await finder.video(for: track).url.scheme == "https")
    }

    @Test func lyrics() async throws {
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let track = try #require(try await catalog.search("rick astley never gonna give you up", scope: .songs).tracks.first)
        let lyrics = try #require(try await LyricsRepository(folder: folder).lyrics(for: track))
        print("LIVE lyrics: \(lyrics.sync), \(lyrics.lines.count) lines")
        #expect(lyrics.lines.count > 20)
        #expect(lyrics.sync != .none)
    }

    /// Free services come and go, so some of them may miss.
    @Test func lyricsSources() async throws {
        let folder = Fixture.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let track = try #require(try await catalog.search("the weeknd blinding lights", scope: .songs).tracks.first)
        let repository = LyricsRepository(folder: folder)
        let found = await withTaskGroup(of: Lyrics?.self) { group in
            for source in LyricsSource.allCases {
                group.addTask {
                    do {
                        let lyrics = try await repository.lyrics(for: track, from: source)
                        print("LIVE lyrics from \(source): \(lyrics.map { "\($0.sync), \($0.lines.count) lines, \($0.lines[0].text)" } ?? "none")")
                        return lyrics
                    } catch {
                        print("LIVE lyrics from \(source): \(error)")
                        return nil
                    }
                }
            }
            return await group.reduce(into: [Lyrics]()) { all, lyrics in if let lyrics { all.append(lyrics) } }
        }
        #expect(found.count >= 6)
        #expect(found.allSatisfy { $0.lines.count > 10 })
    }

    @Test func lyricsInOtherWords() async throws {
        let repository = LyricsRepository(folder: Fixture.temporaryFolder())
        func lines(_ texts: String...) -> [LyricLine] { texts.enumerated().map { LyricLine(id: $0.offset, text: $0.element, start: 0, end: 0) } }
        let romanized = try await repository.romanize(lines("夜に駆ける", "二人だけの空が広がる夜に"))
        let translated = try await repository.translate(lines("Kesariya tera ishq hai piya", "Rang jaaun jo main haath lagaun"), to: "en")
        print("LIVE romanized: \(romanized), translated: \(translated)")
        #expect(romanized.count == 2 && translated.count == 2)
        #expect(romanized[0]?.lowercased().hasPrefix("yoru") == true)
    }

    @Test func recognition() async throws {
        let stream = try await YouTubeStreamResolver().stream(for: Track(id: "dQw4w9WgXcQ", title: "", artists: []), quality: .low, fresh: false)
        guard case .remote(let url, let headers) = stream.source else { Issue.record("not a file address"); return }
        let folder = Fixture.temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let media = StreamedMedia(url, headers: headers)
        let length = try await media.layout().length
        var file = Data()
        while Int64(file.count) < length { file += try await media.data(at: Int64(file.count)) }
        let song = folder.appending(path: "song.m4a")
        try file.write(to: song)

        let asset = AVURLAsset(url: song)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
        ])
        reader.add(output)
        #expect(reader.startReading())
        var sound: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            if let block = buffer.dataBuffer { sound += try block.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }
        }
        // The service sometimes names a song that borrows from this one, so ask at a few places.
        var titles: [String] = []
        for second in [20, 45, 80, 130] {
            let part = Array(sound.dropFirst(second * 16_000).prefix(13 * 16_000))
            let (chunks, continuation) = AsyncStream<[Float]>.makeStream()
            for start in stride(from: 0, to: part.count, by: 4_000) { continuation.yield(Array(part[start..<min(part.count, start + 4_000)])) }
            continuation.finish()
            titles.append((try? await SongRecognizer(listen: { Recording(rate: 16_000, chunks: chunks) }).recognize().title) ?? "nothing")
        }
        print("LIVE recognized: \(titles)")
        #expect(titles.filter { $0.localizedCaseInsensitiveContains("never gonna give you up") }.count >= 2)
    }

    @Test func headphones() async throws {
        let catalog = HeadphoneCatalog(file: Fixture.temporaryFolder().appendingPathExtension("md"))
        // GitHub turns shared addresses like CI's away now and then.
        for attempt in 1...4 {
            do {
                let model = try #require(try await catalog.models(matching: "sennheiser hd 600").first)
                #expect(try await catalog.profile(of: model).filters.count > 4)
                return
            } catch LastWaveError.http(let status) where attempt < 4 && status >= 429 {
                try await Task.sleep(for: .seconds(3 * attempt))
            }
        }
    }

    @Test(arguments: [
        "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M", "https://music.apple.com/us/playlist/todays-hits/pl.f4d106fed2bd41149aaacabb233eb5eb",
    ])
    func publicPlaylists(address: String) async throws {
        let list = switch try #require(PlaylistLink(address)) {
        case .spotify(let id): try await PublicPlaylists().spotify(id: id)
        case .appleMusic(let url): try await PublicPlaylists().appleMusic(url)
        case .youTube, .short: ImportedList(title: "", rows: [])
        }
        #expect(list.rows.count > 10)
    }

    @Test @MainActor func aPrivateJamRoomOpensAndCloses() async {
        let jam = JamSession(player: DemoPlayer(), catalog: catalog)
        jam.start(as: "CI", isOpen: false)
        #expect(await eventually(within: 20) { jam.room?.code.isEmpty == false })
        jam.leave()
        #expect(jam.state == .idle)
    }
}
