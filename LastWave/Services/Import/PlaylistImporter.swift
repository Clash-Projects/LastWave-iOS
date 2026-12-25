import Foundation
import Observation

@MainActor
@Observable
final class PlaylistImporter: PlaylistImporting {
    private(set) var state = ImportState.idle

    @ObservationIgnored private let catalog: any MusicCatalog
    @ObservationIgnored private let library: any LibraryStoring
    @ObservationIgnored private let accounts: any AccountManaging
    @ObservationIgnored private let pages: PublicPlaylists
    @ObservationIgnored private var work: Task<Void, Never>?

    private static let searchesAtOnce = 4

    init(catalog: any MusicCatalog, library: any LibraryStoring, accounts: any AccountManaging, pages: PublicPlaylists = PublicPlaylists()) {
        self.catalog = catalog
        self.library = library
        self.accounts = accounts
        self.pages = pages
    }

    func start(_ source: ImportSource) {
        guard !state.isRunning else { return }
        state = .reading
        work = Task {
            do {
                let result = try await run(source)
                if !Task.isCancelled { state = .finished(result) }
            } catch {
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
            }
        }
    }

    func reset() {
        work?.cancel()
        state = .idle
    }

    private func run(_ source: ImportSource) async throws -> ImportResult {
        let list = try await read(source)
        try Task.checkCancellation()
        let (found, missing) = try await match(list)
        try Task.checkCancellation()
        let tracks = MusicParser.unique(list.tracks + found)
        guard !tracks.isEmpty else { throw LastWaveError.notFound("None of these songs could be found on YouTube Music.") }
        var result = ImportResult(title: list.title, found: tracks.count, missing: missing, isCutShort: list.isCutShort)
        if case .likedSongs = source {
            library.merge(LibraryBackup(liked: tracks))
        } else {
            result.playlistID = library.createPlaylist(named: list.title, tracks: tracks).id
        }
        return result
    }

    // MARK: Reading

    private func read(_ source: ImportSource) async throws -> ImportedList {
        switch source {
        case .link(let text):
            guard var link = PlaylistLink(text) else {
                throw LastWaveError.invalidInput("That is not a link to a playlist on Spotify, Apple Music or YouTube.")
            }
            if case .short(let url) = link {
                guard let target = try await pages.target(of: url) else { throw LastWaveError.invalidInput("That link doesn't lead to a playlist.") }
                link = target
            }
            return try await read(link)
        case .file(let url): return try await Self.read(url)
        case .playlist(let service, let id, _): return try await accounts.songs(of: service, playlist: id)
        case .likedSongs(let service): return try await accounts.songs(of: service, playlist: nil)
        }
    }

    private func read(_ link: PlaylistLink) async throws -> ImportedList {
        // With a login all songs can be read, and private playlists too.
        func signedIn(_ service: MusicService, _ id: String) async -> ImportedList? {
            guard accounts.account(for: service)?.isExpired == false else { return nil }
            return try? await accounts.songs(of: service, playlist: id)
        }
        switch link {
        case .youTube(let id):
            if let list = await signedIn(.youTube, id), !list.tracks.isEmpty { return list }
            let playlist = try await catalog.playlist(id: id)
            return ImportedList(title: playlist.summary.title, rows: [], tracks: playlist.tracks)
        case .spotify(let id):
            if let list = await signedIn(.spotify, id), !list.rows.isEmpty { return list }
            return try await pages.spotify(id: id)
        case .appleMusic(let url): return try await pages.appleMusic(url)
        case .short: throw LastWaveError.invalidInput("That link doesn't lead to a playlist.")
        }
    }

    /// Off the main thread; files in iCloud may have to be downloaded first.
    private nonisolated static func read(_ file: URL) async throws -> ImportedList { try PlaylistFile.read(file) }

    // MARK: Matching

    private func match(_ list: ImportedList) async throws -> (found: [Track], missing: [String]) {
        let rows = list.rows
        guard !rows.isEmpty else { return ([], []) }
        state = .matching(title: list.title, done: 0, total: rows.count)
        let finder = SongFinder(catalog: catalog)
        var found = [Track?](repeating: nil, count: rows.count)
        var lastError: (any Error)?
        var failures = 0
        await withTaskGroup(of: (Int, Result<Track?, any Error>).self) { group in
            var next = 0
            func search() {
                guard next < rows.count, !Task.isCancelled else { return }
                let index = next
                next += 1
                group.addTask {
                    do { return (index, .success(try await finder.find(rows[index]))) } catch { return (index, .failure(error)) }
                }
            }
            for _ in 0..<Self.searchesAtOnce { search() }
            var done = 0
            for await (index, answer) in group {
                done += 1
                switch answer {
                case .success(let track): found[index] = track
                case .failure(let error):
                    failures += 1
                    lastError = error
                }
                if !Task.isCancelled { state = .matching(title: list.title, done: done, total: rows.count) }
                search()
            }
        }
        // A few unanswered searches count as not found. Many mean that something is wrong, and half a playlist helps nobody.
        if let lastError, failures * 5 > rows.count { throw lastError }
        let missing = zip(rows, found).filter { $1 == nil }.map { row, _ in
            [row.title.isEmpty ? row.videoID ?? "" : row.title, row.artist].filter { !$0.isEmpty }.joined(separator: " – ")
        }
        return (found.compactMap(\.self), missing)
    }
}
