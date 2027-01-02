import Foundation

enum MusicService: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case youTube, spotify
    var id: Self { self }

    var title: String {
        switch self {
        case .youTube: "YouTube Music"
        case .spotify: "Spotify"
        }
    }
}

struct MusicAccount: Codable, Hashable, Identifiable, Sendable {
    var service: MusicService
    var name: String
    var artworkURL: URL?
    /// The service no longer accepts the saved login.
    var isExpired = false
    var id: MusicService { service }
}

/// One song another service recommends, before it is found on YouTube Music
/// to actually play. Keeps the recommending service's artwork.
struct RecommendedSong: Equatable, Hashable, Identifiable, Sendable {
    var title: String
    var artist: String
    var album: String?
    var duration: TimeInterval?
    var artworkURL: URL?
    /// The recommending service's own ID, when it gave one.
    var sourceID: String?
    var id: String { sourceID ?? "\(title)-\(artist)" }
    var row: ImportedRow { ImportedRow(title: title, artist: artist, album: album, duration: duration) }
}

/// One of the channels behind a Google login. Each has its own library.
struct YouTubeChannel: Hashable, Identifiable, Sendable {
    var name: String
    var handle: String?
    var artworkURL: URL?
    /// Nil for the login's own channel.
    var pageID: String?
    var userIndex: Int
    var isActive: Bool
    var id: String { "\(userIndex)/\(pageID ?? "")" }
}

/// Implemented by `AccountStore`.
@MainActor
protocol AccountManaging: AnyObject, Observable {
    var accounts: [MusicAccount] { get }
    /// Takes a cookie header, a cookies.txt file or a JSON export; for Spotify also the bare `sp_dc` value.
    func connect(_ service: MusicService, cookies: String) async throws
    func disconnect(_ service: MusicService)
    func channels() async throws -> [YouTubeChannel]
    func select(_ channel: YouTubeChannel)

    /// The account's playlists, without its liked songs.
    func playlists(of service: MusicService) async throws -> [PlaylistSummary]
    /// The songs of one playlist, or the liked songs when `playlist` is nil.
    func songs(of service: MusicService, playlist: String?) async throws -> ImportedList
    /// Songs Spotify recommends for this listener. Throws when Spotify is
    /// not connected, so callers can fall back to YouTube Music.
    func spotifyRecommendations() async throws -> [RecommendedSong]
}

/// Keeps likes and playlists the same here and on YouTube Music. Implemented by `LibrarySync`.
@MainActor
protocol LibrarySyncing: AnyObject, Observable {
    var isOn: Bool { get }
    var isRunning: Bool { get }
    var lastSync: Date? { get }
    /// Why the last try failed.
    var problem: String? { get }
    func setOn(_ on: Bool)
    /// Call now and then while the app is open; does nothing when the last sync is recent.
    func refresh()
    func syncNow()
}

/// Keeps the history the same here and on YouTube Music. Implemented by `HistorySync`.
@MainActor
protocol HistorySyncing: LibrarySyncing {
    func report(_ listen: Listen)
    /// Clears the history here, and keeps the sync from bringing it back.
    func clear()
}

extension AccountManaging {
    func account(for service: MusicService) -> MusicAccount? { accounts.first { $0.service == service } }
}
