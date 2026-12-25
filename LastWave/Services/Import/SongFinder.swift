import Foundation

/// Finds a song from somewhere else on YouTube Music.
struct SongFinder: Sendable {
    let catalog: any MusicCatalog

    func find(_ row: ImportedRow) async throws -> Track? {
        if let id = row.videoID, let track = try await catalog.track(id: id) { return track }
        guard !row.title.isEmpty else { return nil }
        let queries = SongMatcher.queries(for: SongIdentity(row, artist: row.artist))
        for query in queries.prefix(3) {
            if let track = Self.best(try await catalog.search(query, scope: .songs).tracks, for: row) { return track }
        }
        // Some songs are there as videos only.
        guard let query = queries.first else { return nil }
        return Self.best(try await catalog.search(query, scope: .videos).videos, for: row)
    }

    static func best(_ found: [Track], for row: ImportedRow) -> Track? {
        let rated = found.prefix(10).compactMap { track -> (track: Track, score: Int)? in
            let song = SongIdentity(track)
            // Plain lists often name no artist. The title still has to fit.
            return SongMatcher.score(song, for: SongIdentity(row, artist: row.artist.isEmpty ? song.artist : row.artist)).map { (track, $0) }
        }
        return rated.max { $0.score < $1.score }?.track
    }
}

private extension SongIdentity {
    init(_ row: ImportedRow, artist: String) {
        self.init(title: row.title, artist: artist, album: row.album ?? "", duration: row.duration ?? 0)
    }
}
