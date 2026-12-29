import Foundation
import Observation

@MainActor
@Observable
final class DemoAccounts: AccountManaging {
    private(set) var accounts = [MusicAccount(service: .youTube, name: "Mira Vale", artworkURL: DemoContent.artists.first?.artworkURL)]

    func connect(_ service: MusicService, cookies: String) async throws { accounts.append(MusicAccount(service: service, name: "Mira Vale")) }
    func disconnect(_ service: MusicService) { accounts.removeAll { $0.service == service } }
    func channels() async throws -> [YouTubeChannel] {
        [
            YouTubeChannel(name: "Mira Vale", handle: "@miravale", userIndex: 0, isActive: true),
            YouTubeChannel(name: "Glass Garden", handle: "@glassgarden", pageID: "1", userIndex: 0, isActive: false),
        ]
    }
    func select(_ channel: YouTubeChannel) {}
    func playlists(of service: MusicService) async throws -> [PlaylistSummary] { DemoContent.playlists }
    func songs(of service: MusicService, playlist: String?) async throws -> ImportedList {
        ImportedList(title: "Night Drive", rows: [], tracks: DemoContent.tracks)
    }
    func spotifyRecommendations() async throws -> [RecommendedSong] {
        DemoContent.tracks.map {
            RecommendedSong(title: $0.title, artist: $0.artistLine, album: $0.album?.title,
                            duration: $0.duration, artworkURL: $0.artworkURL, sourceID: $0.id)
        }
    }
}

@MainActor
@Observable
final class DemoSync: HistorySyncing {
    private(set) var isOn = true
    let isRunning = false
    let lastSync: Date? = Date(timeIntervalSinceNow: -300)
    let problem: String? = nil
    func setOn(_ on: Bool) { isOn = on }
    func refresh() {}
    func syncNow() {}
    func report(_ listen: Listen) {}
    func clear() {}
}

@MainActor
@Observable
final class DemoImporter: PlaylistImporting {
    private(set) var state = ImportState.finished(
        ImportResult(title: "Night Drive", found: 48, missing: ["Paper Lanterns – The Quiet Hours", "Low Tide – Mira Vale"], isCutShort: false)
    )
    func start(_ source: ImportSource) { state = .matching(title: "Night Drive", done: 12, total: 50) }
    func reset() { state = .idle }
}

struct DemoVideos: CanvasProviding, VideoProviding {
    func canvas(for track: Track) async -> CanvasLoop? { nil }
    func video(for track: Track) async throws -> MusicVideo { throw LastWaveError.notFound("There is no video for this song.") }
}

struct DemoHeadphones: HeadphoneProviding {
    func models(matching query: String) async throws -> [HeadphoneModel] { [HeadphoneModel(name: query, source: "Demo", path: query)] }
    func profile(of model: HeadphoneModel) async throws -> HeadphoneProfile { HeadphoneProfile(model: model, preamp: 0, filters: [.flat]) }
}

struct DemoPodcasts: PodcastCatalog {
    func podcastShelves() async throws -> [PodcastShelf] {
        [PodcastShelf(title: "Popular Shows", shows: DemoContent.podcasts), PodcastShelf(title: "New Episodes", episodes: DemoContent.episodes)]
    }
    func podcast(_ show: PodcastShow) async throws -> PodcastPage {
        let known = DemoContent.podcasts.first { $0.id == show.id } ?? show
        return PodcastPage(
            show: known, about: "Conversations about records, and the rooms they were made in.",
            episodes: EpisodeList(episodes: DemoContent.episodes, continuation: nil)
        )
    }
    func episodes(of show: PodcastShow, continuation: String) async throws -> EpisodeList { EpisodeList(episodes: [], continuation: nil) }
    func searchPodcasts(_ query: String) async throws -> PodcastShelf {
        PodcastShelf(title: "Results", shows: DemoContent.podcasts, episodes: DemoContent.episodes)
    }
}

@MainActor
@Observable
final class DemoPodcastStore: PodcastStoring {
    private(set) var followed = Array(DemoContent.podcasts.prefix(2))
    private(set) var progress = Dictionary(uniqueKeysWithValues: DemoContent.episodes.prefix(1).map {
        ($0.id, EpisodeProgress(track: $0.track, position: 700, duration: $0.track.duration ?? 0, date: .now))
    })
    func setFollowed(_ show: PodcastShow, _ followed: Bool) {
        self.followed.removeAll { $0.id == show.id }
        if followed { self.followed.insert(show, at: 0) }
    }
    func record(_ position: TimeInterval, of duration: TimeInterval, in track: Track) {}
}

struct DemoRecognizer: SongRecognizing {
    func recognize() async throws -> RecognizedSong { RecognizedSong(title: "Paper Lanterns", artist: "Mira Vale", album: "Slow Harbour") }
}

@MainActor
@Observable
final class DemoJam: JamProviding {
    private(set) var state = JamState.active(JamRoom(
        code: "BLUE42", userID: "1", hostID: "1", isOpen: true, members: [JamMember(id: "1", name: "Mira"), JamMember(id: "2", name: "Theo")]
    ))
    private(set) var messages = [
        JamMessage(id: "1", senderID: "2", sender: "Theo", text: "This one again!", date: Date(timeIntervalSince1970: 1_798_000_000)),
        JamMessage(id: "2", senderID: "1", sender: "Mira", text: "Always.", date: Date(timeIntervalSince1970: 1_798_000_060), quote: "Theo: This one again!"),
    ]
    let notice: String? = nil
    func start(as name: String, isOpen: Bool) {}
    func join(_ code: String, as name: String) {}
    func leave() { state = .idle }
    func send(_ text: String, replyingTo message: JamMessage.ID?) {}
    func setOpen(_ isOpen: Bool) {}
    func setCohost(_ member: JamMember.ID, _ isCohost: Bool) {}
    func listeners() async -> [String: Int] { ["INDIA": 12, "WORLD": 7] }
}
