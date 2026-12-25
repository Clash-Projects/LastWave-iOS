import Foundation

/// One song of a playlist from somewhere else, before it is found on YouTube Music.
struct ImportedRow: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String?
    var duration: TimeInterval?
    /// Known when the list came from YouTube.
    var videoID: String?
}

struct ImportedList: Equatable, Sendable {
    var title: String
    var rows: [ImportedRow]
    /// Songs that need no search.
    var tracks: [Track] = []
    /// The source shows strangers only the first songs.
    var isCutShort = false
}

enum ImportSource: Hashable, Sendable {
    /// Any text a person might paste.
    case link(String)
    case file(URL)
    case playlist(MusicService, id: String, title: String)
    case likedSongs(MusicService)
}

struct ImportResult: Hashable, Sendable {
    var title: String
    var found: Int
    /// "Title – Artist" of the songs that could not be found.
    var missing: [String]
    var isCutShort: Bool
    /// Nil when the songs went to Liked Songs.
    var playlistID: UserPlaylist.ID?
}

enum ImportState: Hashable, Sendable {
    case idle
    case reading
    case matching(title: String, done: Int, total: Int)
    case finished(ImportResult)
    case failed(String)

    var isRunning: Bool {
        switch self {
        case .reading, .matching: true
        case .idle, .finished, .failed: false
        }
    }
}

/// Implemented by `PlaylistImporter`. One import runs at a time and goes on when its screen is closed.
@MainActor
protocol PlaylistImporting: AnyObject, Observable {
    var state: ImportState { get }
    func start(_ source: ImportSource)
    /// Stops a running import without saving anything, or puts away the last result.
    func reset()
}

/// Everything the user made in the app. Logins and addon addresses are never part of it.
struct LibraryBackup: Codable, Sendable {
    var version = 1
    var createdAt = Date.now
    var liked: [Track] = []
    var playlists: [UserPlaylist] = []
    var savedAlbums: [AlbumSummary] = []
    var savedArtists: [ArtistSummary] = []
    var history: [HistoryEntry] = []
}
