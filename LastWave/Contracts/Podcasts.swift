import Foundation
import Observation

struct PodcastShow: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var publisher: String?
    var artworkURL: URL?
}

struct PodcastEpisode: Hashable, Identifiable, Sendable {
    /// What the player gets; its `podcast` is always set.
    var track: Track
    /// As YouTube words it, for example "4d ago".
    var published: String?
    var about: String?

    var id: Track.ID { track.id }
}

struct PodcastShelf: Hashable, Identifiable, Sendable {
    var title: String
    var shows: [PodcastShow] = []
    var episodes: [PodcastEpisode] = []

    var id: String { title }
}

struct PodcastPage: Hashable, Sendable {
    var show: PodcastShow
    var about: String?
    var episodes: EpisodeList
}

struct EpisodeList: Hashable, Sendable {
    var episodes: [PodcastEpisode]
    /// Pass back for older episodes; nil at the end.
    var continuation: String?
}

/// Implemented by `YouTubeCatalog`.
protocol PodcastCatalog: Sendable {
    func podcastShelves() async throws -> [PodcastShelf]
    func podcast(_ show: PodcastShow) async throws -> PodcastPage
    func episodes(of show: PodcastShow, continuation: String) async throws -> EpisodeList
    /// One shelf with the shows and episodes that match.
    func searchPodcasts(_ query: String) async throws -> PodcastShelf
}

struct EpisodeProgress: Codable, Hashable, Sendable {
    var track: Track
    var position: TimeInterval
    var duration: TimeInterval
    var date: Date

    /// Credits and goodbyes don't count.
    var isFinished: Bool { duration > 0 && position >= duration * 0.95 }
    var fraction: Double { duration > 0 ? min(1, position / duration) : 0 }
}

/// Implemented by `PodcastStore`.
@MainActor
protocol PodcastStoring: AnyObject, Observable {
    /// Newest first.
    var followed: [PodcastShow] { get }
    var progress: [Track.ID: EpisodeProgress] { get }
    func setFollowed(_ show: PodcastShow, _ followed: Bool)
    func record(_ position: TimeInterval, of duration: TimeInterval, in track: Track)
}

extension PodcastStoring {
    func isFollowed(_ show: PodcastShow) -> Bool { followed.contains { $0.id == show.id } }

    /// Where to go on; zero for new and finished episodes.
    func resumePosition(in track: Track) -> TimeInterval {
        guard let saved = progress[track.id], !saved.isFinished else { return 0 }
        return saved.position
    }

    /// Started episodes, the last heard first.
    var unfinished: [EpisodeProgress] { progress.values.filter { !$0.isFinished }.sorted { $0.date > $1.date } }
}
