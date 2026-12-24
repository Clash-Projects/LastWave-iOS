import Foundation
import Observation
import SwiftUI

/// Views read these arrays; the database follows in the background.
@MainActor
@Observable
final class LibraryStore: LibraryStoring {
    private(set) var liked: [Track]
    private(set) var playlists: [UserPlaylist]
    private(set) var savedAlbums: [AlbumSummary]
    private(set) var savedArtists: [ArtistSummary]
    private(set) var history: [HistoryEntry]
    private(set) var recentSearches: [String]
    /// Rows ask for this while scrolling, so it must not walk `liked`.
    private var likedIDs: Set<Track.ID>

    private static let historyLimit = 1_000
    private static let searchLimit = 20

    @ObservationIgnored private let database: LibraryDatabase
    /// The last write; each one waits for the one before, so they land in order.
    @ObservationIgnored private var writing: Task<Void, Never>?

    init(folder: URL = .applicationSupportDirectory.appending(path: "Library")) {
        // shortcut: reads everything on the main thread at launch, move it off when libraries reach tens of thousands of songs.
        let database = LibraryDatabase(folder: folder)
        self.database = database
        let liked = database.entries(of: .liked, as: Track.self)
        self.liked = liked
        likedIDs = Set(liked.map(\.id))
        playlists = database.entries(of: .playlists, as: UserPlaylist.self)
        savedAlbums = database.entries(of: .albums, as: AlbumSummary.self)
        savedArtists = database.entries(of: .artists, as: ArtistSummary.self)
        history = database.entries(of: .history, as: HistoryEntry.self)
        recentSearches = database.entries(of: .searches, as: String.self)
    }

    /// Returns once everything so far is on disk.
    func finishWriting() async { await writing?.value }

    // MARK: Likes and saved items

    func isLiked(_ trackID: Track.ID) -> Bool { likedIDs.contains(trackID) }

    func setLiked(_ track: Track, _ liked: Bool) {
        guard liked != isLiked(track.id) else { return }
        if liked {
            self.liked.insert(track, at: 0)
            likedIDs.insert(track.id)
            write(.put(.liked, id: track.id, date: .now, movesToTop: true, track))
        } else {
            self.liked.removeAll { $0.id == track.id }
            likedIDs.remove(track.id)
            write(.remove(.liked, ids: [track.id]))
        }
    }

    func isSaved(_ item: CatalogItem) -> Bool {
        switch item {
        case .album(let album): savedAlbums.contains { $0.id == album.id }
        case .artist(let artist): savedArtists.contains { $0.id == artist.id }
        case .track, .playlist: false
        }
    }

    func setSaved(_ item: CatalogItem, _ saved: Bool) {
        guard saved != isSaved(item) else { return }
        switch item {
        case .album(let album):
            if saved { savedAlbums.insert(album, at: 0) } else { savedAlbums.removeAll { $0.id == album.id } }
            write(saved ? .put(.albums, id: album.id, date: .now, movesToTop: true, album) : .remove(.albums, ids: [album.id]))
        case .artist(let artist):
            if saved { savedArtists.insert(artist, at: 0) } else { savedArtists.removeAll { $0.id == artist.id } }
            write(saved ? .put(.artists, id: artist.id, date: .now, movesToTop: true, artist) : .remove(.artists, ids: [artist.id]))
        case .track, .playlist: break
        }
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(named name: String, tracks: [Track]) -> UserPlaylist {
        let playlist = UserPlaylist(id: UUID(), name: name, tracks: tracks, modifiedAt: .now)
        playlists.insert(playlist, at: 0)
        write(.put(.playlists, id: playlist.id.uuidString, date: .now, movesToTop: true, playlist))
        return playlist
    }

    func renamePlaylist(_ id: UserPlaylist.ID, to name: String) { edit(id) { $0.name = name } }

    func deletePlaylist(_ id: UserPlaylist.ID) {
        playlists.removeAll { $0.id == id }
        write(.remove(.playlists, ids: [id.uuidString]))
    }

    func add(_ tracks: [Track], to id: UserPlaylist.ID) { edit(id) { $0.tracks += tracks } }

    func removeTracks(at offsets: IndexSet, from id: UserPlaylist.ID) { edit(id) { $0.tracks.remove(atOffsets: offsets) } }

    func moveTracks(in id: UserPlaylist.ID, fromOffsets source: IndexSet, toOffset destination: Int) {
        edit(id) { $0.tracks.move(fromOffsets: source, toOffset: destination) }
    }

    private func edit(_ id: UserPlaylist.ID, _ change: (inout UserPlaylist) -> Void) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        var playlist = playlists[index]
        change(&playlist)
        playlist.modifiedAt = .now
        playlists[index] = playlist
        write(.put(.playlists, id: id.uuidString, date: .now, movesToTop: false, playlist))
    }

    // MARK: History and searches

    func recordPlay(_ track: Track) {
        var entry = HistoryEntry(id: UUID(), track: track, playedAt: .now)
        if let latest = history.first, latest.track.id == track.id {
            entry.id = latest.id
            history[0] = entry
        } else {
            history.insert(entry, at: 0)
        }
        write(.put(.history, id: entry.id.uuidString, date: entry.playedAt, movesToTop: true, entry))
        if history.count > Self.historyLimit {
            write(.remove(.history, ids: history.dropFirst(Self.historyLimit).map(\.id.uuidString)))
            history.removeSubrange(Self.historyLimit...)
        }
    }

    func clearHistory() {
        history = []
        write(.clear(.history))
    }

    func recordSearch(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        recentSearches.removeAll { $0.lowercased() == query.lowercased() }
        recentSearches.insert(query, at: 0)
        write(.put(.searches, id: query.lowercased(), date: .now, movesToTop: true, query))
        if recentSearches.count > Self.searchLimit {
            write(.remove(.searches, ids: recentSearches.dropFirst(Self.searchLimit).map { $0.lowercased() }))
            recentSearches.removeSubrange(Self.searchLimit...)
        }
    }

    func clearRecentSearches() {
        recentSearches = []
        write(.clear(.searches))
    }

    private func write(_ change: LibraryDatabase.Change) {
        writing = Task.detached(priority: .utility) { [database, writing] in
            await writing?.value
            database.apply(change)
        }
    }
}
