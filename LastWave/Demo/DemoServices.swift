import Foundation
import Observation

extension AppServices {
    /// In-memory services with made-up content; nothing touches the network or the disk.
    static func demo() -> AppServices {
        let settings = AppSettings(store: UserDefaults(suiteName: "demo") ?? .standard)
        settings.transition = .automix
        settings.automixLength = 12
        return AppServices(
            settings: settings,
            catalog: DemoCatalog(),
            lyrics: DemoLyrics(),
            player: DemoPlayer(),
            library: DemoLibrary(),
            downloads: DemoDownloads(),
            playCache: PlayCache(settings: settings, folder: .temporaryDirectory.appending(path: "DemoPlayCache")),
            addons: DemoAddons(),
            listens: DemoListens(),
            scrobbler: DemoScrobbler(),
            accounts: DemoAccounts(),
            sync: DemoSync(),
            historySync: DemoSync(),
            importer: DemoImporter(),
            canvases: DemoVideos(),
            videos: DemoVideos(),
            headphones: DemoHeadphones(),
            podcasts: DemoPodcasts(),
            podcastStore: DemoPodcastStore(),
            recognizer: DemoRecognizer(),
            jam: DemoJam(),
            covers: CoverStore(finder: CoverFinder(catalog: DemoCatalog())),
            localMusic: LocalMusicStore(folder: .temporaryDirectory.appending(path: "DemoLocalMusic"))
        )
    }
}

struct DemoLyrics: LyricsProviding {
    func lyrics(for track: Track) async throws -> Lyrics? { DemoContent.lyrics }

    func lyrics(for track: Track, from source: LyricsSource) async throws -> Lyrics? {
        var lyrics = DemoContent.lyrics
        lyrics.source = source.title
        switch source {
        case .kugou, .unison: return nil
        case .betterLyrics: throw URLError(.timedOut)
        case .lrclib, .youTubeMusic: lyrics.sync = .line
        default: break
        }
        return lyrics
    }

    func choose(_ lyrics: Lyrics?, for track: Track) async {}
    func translate(_ lines: [LyricLine], to language: String) async throws -> [LyricLine.ID: String] { [:] }
    func romanize(_ lines: [LyricLine]) async throws -> [LyricLine.ID: String] { [:] }
}

struct DemoCatalog: MusicCatalog {
    func home(continuation: String?) async throws -> HomePage { DemoContent.home }

    func search(_ query: String, scope: SearchScope) async throws -> SearchResults {
        SearchResults(
            topResult: DemoContent.artists.first.map(CatalogItem.artist),
            tracks: Array(DemoContent.tracks.prefix(6)),
            albums: DemoContent.albums,
            artists: DemoContent.artists,
            playlists: DemoContent.playlists
        )
    }

    func suggestions(for query: String) async throws -> [String] {
        ["mira vale", "mira vale slow harbour", "mira vale live"]
    }

    func album(id: String) async throws -> AlbumDetail {
        guard let summary = DemoContent.albums.first(where: { $0.id == id }) ?? DemoContent.albums.first else {
            throw LastWaveError.notFound("No such album")
        }
        return AlbumDetail(summary: summary, tracks: DemoContent.tracks.filter { $0.album?.id == summary.id })
    }

    func artist(id: String) async throws -> ArtistDetail {
        guard let summary = DemoContent.artists.first(where: { $0.id == id }) ?? DemoContent.artists.first else {
            throw LastWaveError.notFound("No such artist")
        }
        return ArtistDetail(
            summary: summary,
            description: "Songs written between ferry timetables and other people's kitchens.",
            topTracks: DemoContent.tracks.filter { $0.artists.first?.id == summary.id },
            shelves: Array(DemoContent.home.shelves.dropFirst())
        )
    }

    func playlist(id: String) async throws -> PlaylistDetail {
        guard let summary = DemoContent.playlists.first(where: { $0.id == id }) ?? DemoContent.playlists.first else {
            throw LastWaveError.notFound("No such playlist")
        }
        return PlaylistDetail(summary: summary, tracks: DemoContent.tracks)
    }

    func radio(for track: Track) async throws -> [Track] { DemoContent.tracks.filter { $0.id != track.id } }
}

@MainActor
@Observable
final class DemoPlayer: PlayerControlling {
    private(set) var state: PlaybackState = .playing
    private(set) var queue = DemoContent.tracks.map { QueueEntry(track: $0) }
    private(set) var currentIndex: Int? = 0
    /// Fixed, so screenshots are the same on every run.
    private(set) var position: TimeInterval = 14.2
    private(set) var isShuffled = false
    private(set) var repeatMode: RepeatMode = .off
    private(set) var rate: Float = 1
    private(set) var sleepTimer: SleepTimer?
    let streamQuality: StreamQuality? = StreamQuality(codec: .flac, bitDepth: 24, sampleRate: 96_000)
    let streamProvider: String? = "LastWave"
    let lastMix: MixStatus? = DemoContent.mix(isRunning: [.nowMixing, .mixDetail].contains(LaunchOptions().screen))
    let smartArrangeNote: String? = nil
    var allowsAutoplay = true
    var staysAwake = false

    var duration: TimeInterval { current?.duration ?? 0 }
    /// Pictures need a clock that stands still, clips one that runs.
    private let startedAt = UserDefaults.standard.bool(forKey: "moves") ? Date.now : nil
    func livePosition(at date: Date) -> TimeInterval { position + (startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0) }

    func play(_ tracks: [Track], startingAt index: Int) {
        queue = tracks.map { QueueEntry(track: $0) }
        currentIndex = tracks.indices.contains(index) ? index : nil
        position = 0
        state = currentIndex == nil ? .idle : .playing
    }

    func resume() { if currentIndex != nil { state = .playing } }
    func pause() { if currentIndex != nil { state = .paused } }
    func next() { step(1) }
    func previous() { position > 3 ? seek(to: 0) : step(-1) }
    func seek(to position: TimeInterval) { self.position = min(max(0, position), duration) }

    func jump(to entryID: QueueEntry.ID) {
        guard let index = queue.firstIndex(where: { $0.id == entryID }) else { return }
        currentIndex = index
        position = 0
    }

    func playNext(_ tracks: [Track]) {
        queue.insert(contentsOf: tracks.map { QueueEntry(track: $0) }, at: currentIndex.map { $0 + 1 } ?? 0)
    }

    func append(_ tracks: [Track]) { queue += tracks.map { QueueEntry(track: $0) } }

    func removeFromQueue(_ entryID: QueueEntry.ID) {
        editQueue { $0.removeAll { $0.id == entryID } }
    }

    func moveQueue(fromOffsets source: IndexSet, toOffset destination: Int) {
        editQueue { queue in
            let moved = source.map { queue[$0] }
            let target = destination - source.count(in: 0..<destination)
            for index in source.reversed() { queue.remove(at: index) }
            queue.insert(contentsOf: moved, at: target)
        }
    }

    func setShuffled(_ on: Bool) { isShuffled = on }
    func setRepeatMode(_ mode: RepeatMode) { repeatMode = mode }
    func setRate(_ rate: Float) { self.rate = rate }
    func setSleepTimer(_ timer: SleepTimer?) { sleepTimer = timer }

    private func step(_ offset: Int) {
        guard let currentIndex, queue.indices.contains(currentIndex + offset) else { return }
        self.currentIndex = currentIndex + offset
        position = 0
    }

    private func editQueue(_ change: (inout [QueueEntry]) -> Void) {
        let playing = currentEntry?.id
        change(&queue)
        currentIndex = queue.firstIndex { $0.id == playing }
    }
}

@MainActor
@Observable
final class DemoLibrary: LibraryStoring {
    private(set) var liked = Array(DemoContent.tracks.prefix(7))
    private(set) var playlists = [
        UserPlaylist(id: UUID(), name: "Rainy Commute", tracks: Array(DemoContent.tracks.suffix(6)), modifiedAt: .now),
        UserPlaylist(id: UUID(), name: "Cooking", tracks: Array(DemoContent.tracks.prefix(4)), modifiedAt: .now),
    ]
    private(set) var savedAlbums = DemoContent.albums
    private(set) var savedArtists = DemoContent.artists
    private(set) var history = DemoContent.tracks.enumerated().map { index, track in
        HistoryEntry(id: UUID(), track: track, playedAt: Date(timeIntervalSinceNow: -Double(index) * 3_600))
    }
    private(set) var recentSearches = ["mira vale", "glass garden", "late night jazz"]

    func isLiked(_ trackID: Track.ID) -> Bool { liked.contains { $0.id == trackID } }

    func setLiked(_ track: Track, _ liked: Bool) {
        self.liked.removeAll { $0.id == track.id }
        if liked { self.liked.insert(track, at: 0) }
    }

    func isSaved(_ item: CatalogItem) -> Bool {
        switch item {
        case .album(let album): savedAlbums.contains { $0.id == album.id }
        case .artist(let artist): savedArtists.contains { $0.id == artist.id }
        case .track, .playlist: false
        }
    }

    func setSaved(_ item: CatalogItem, _ saved: Bool) {
        switch item {
        case .album(let album):
            savedAlbums.removeAll { $0.id == album.id }
            if saved { savedAlbums.insert(album, at: 0) }
        case .artist(let artist):
            savedArtists.removeAll { $0.id == artist.id }
            if saved { savedArtists.insert(artist, at: 0) }
        case .track, .playlist: break
        }
    }

    func createPlaylist(named name: String, tracks: [Track]) -> UserPlaylist {
        let playlist = UserPlaylist(id: UUID(), name: name, tracks: tracks, modifiedAt: .now)
        playlists.insert(playlist, at: 0)
        return playlist
    }

    func renamePlaylist(_ id: UserPlaylist.ID, to name: String) { edit(id) { $0.name = name } }
    func deletePlaylist(_ id: UserPlaylist.ID) { playlists.removeAll { $0.id == id } }
    func add(_ tracks: [Track], to id: UserPlaylist.ID) { edit(id) { $0.tracks += tracks } }

    func removeTracks(at offsets: IndexSet, from id: UserPlaylist.ID) {
        edit(id) { playlist in
            for index in offsets.reversed() { playlist.tracks.remove(at: index) }
        }
    }

    func moveTracks(in id: UserPlaylist.ID, fromOffsets source: IndexSet, toOffset destination: Int) {
        edit(id) { playlist in
            let moved = source.map { playlist.tracks[$0] }
            for index in source.reversed() { playlist.tracks.remove(at: index) }
            playlist.tracks.insert(contentsOf: moved, at: destination - source.count(in: 0..<destination))
        }
    }

    func merge(_ backup: LibraryBackup) {}

    func recordPlay(_ track: Track) { history.insert(HistoryEntry(id: UUID(), track: track, playedAt: .now), at: 0) }
    func clearHistory() { history = [] }
    func recordSearch(_ query: String) {
        recentSearches.removeAll { $0 == query }
        recentSearches.insert(query, at: 0)
    }
    func clearRecentSearches() { recentSearches = [] }

    private func edit(_ id: UserPlaylist.ID, _ change: (inout UserPlaylist) -> Void) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[index])
    }
}

@MainActor
@Observable
final class DemoDownloads: DownloadManaging {
    private(set) var items: [DownloadItem] = {
        let states: [DownloadItem.State] = [.downloading(0.62), .queued, .failed("No connection"), .done(bytes: 41_200_000), .done(bytes: 38_700_000)]
        return zip(DemoContent.tracks, states).map {
            DownloadItem(track: $0, state: $1, quality: StreamQuality(codec: .flac, bitDepth: 16, sampleRate: 44_100))
        }
    }()

    var totalBytes: Int64 {
        items.reduce(0) { total, item in
            if case .done(let bytes) = item.state { total + bytes } else { total }
        }
    }

    func state(for trackID: Track.ID) -> DownloadItem.State? { items.first { $0.id == trackID }?.state }
    func download(_ tracks: [Track]) { items += tracks.map { DownloadItem(track: $0, state: .queued) } }
    func remove(_ trackID: Track.ID) { items.removeAll { $0.id == trackID } }
    func removeAll() { items = [] }
    func localStream(for trackID: Track.ID) -> AudioStream? { nil }
}

@MainActor
@Observable
final class DemoAddons: AddonManaging {
    private(set) var addons: [InstalledAddon] = ["LastWave", "Home Server"].enumerated().compactMap { index, name in
        URL(string: "https://addon-\(index + 1).example.com").map {
            InstalledAddon(id: UUID(), name: name, version: "1.0.0", baseURL: $0, isEnabled: index == 0)
        }
    }

    func health(of id: InstalledAddon.ID) -> AddonHealth { addons.first?.id == id ? .ok("Working") : .unknown }

    func install(from address: String) async throws -> InstalledAddon {
        guard let url = URL(string: address), url.host() != nil else {
            throw LastWaveError.invalidInput("That doesn't look like an addon address.")
        }
        let addon = InstalledAddon(id: UUID(), name: url.host() ?? "Addon", version: "1.0.0", baseURL: url, isEnabled: true)
        addons.append(addon)
        return addon
    }

    func remove(_ id: InstalledAddon.ID) { addons.removeAll { $0.id == id } }

    func setEnabled(_ id: InstalledAddon.ID, _ enabled: Bool) {
        guard let index = addons.firstIndex(where: { $0.id == id }) else { return }
        addons[index].isEnabled = enabled
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moved = source.map { addons[$0] }
        for index in source.reversed() { addons.remove(at: index) }
        addons.insert(contentsOf: moved, at: destination - source.count(in: 0..<destination))
    }

    func checkHealth(of id: InstalledAddon.ID) async {}
}
