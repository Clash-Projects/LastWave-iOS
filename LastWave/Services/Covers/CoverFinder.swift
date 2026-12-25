import Foundation

/// Asks for the square cover of a song in high quality: Apple Music first, then Deezer, then YouTube Music.
actor CoverFinder {
    enum Answer: Equatable, Sendable { case found(URL), unknown }

    private let catalog: any MusicCatalog
    private let fetch: ServiceFetch
    /// Apple refuses for a while after too many questions.
    private var appleRestsUntil = Date.distantPast

    init(catalog: any MusicCatalog, fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 8, totalTimeout: 12)) {
        self.catalog = catalog
        self.fetch = fetch
    }

    /// `unknown` when nobody has a better picture than the song came with. Throws when somebody who might could not be asked.
    func cover(for track: Track) async throws -> Answer {
        guard track.podcast == nil, !track.title.isEmpty, !track.artists.isEmpty else { return .unknown }
        var song = SongIdentity(track)
        // A video often runs longer than its song, and the cover is the same.
        let isVideo = track.isVideo || track.artworkURL?.host() == "i.ytimg.com"
        if isVideo { song.duration = 0 }
        var problem: (any Error)?
        do { if let url = try await apple(song) { return .found(url) } } catch { problem = error }
        do { if let url = try await deezer(song) { return .found(url) } } catch { problem = error }
        do { if let url = try await youTubeMusic(track, song, isVideo), url != track.artworkURL { return .found(url) } } catch { problem = error }
        if let problem { throw problem }
        return .unknown
    }

    private func apple(_ song: SongIdentity) async throws -> URL? {
        guard appleRestsUntil < .now else { throw LastWaveError.http(status: 429) }
        let query = ["term": query(song), "entity": "song", "limit": "10", "country": Locale.current.region?.identifier ?? "US"]
        let hits: [JSONNode]
        do {
            hits = try await json("https://itunes.apple.com/search", query)["results"].array
        } catch LastWaveError.http(status: let status) where status == 403 || status == 429 {
            appleRestsUntil = .now.addingTimeInterval(60)
            throw LastWaveError.http(status: status)
        }
        let hit = LyricsSource.sameRecording(hits, song) {
            SongIdentity(
                title: $0["trackName"].string ?? "", artist: $0["artistName"].string ?? "", album: $0["collectionName"].string ?? "",
                duration: ($0["trackTimeMillis"].double ?? 0) / 1_000
            )
        }
        return hit?["artworkUrl100"].string.flatMap { URL(string: $0.replacingOccurrences(of: "100x100bb", with: "1200x1200bb")) }
    }

    private func deezer(_ song: SongIdentity) async throws -> URL? {
        let hits = try await json("https://api.deezer.com/search", ["q": query(song), "limit": "10"])["data"].array
        let hit = LyricsSource.sameRecording(hits, song) {
            SongIdentity(
                title: $0["title"].string ?? "", artist: $0["artist", "name"].string ?? "", album: $0["album", "title"].string ?? "",
                duration: $0["duration"].double ?? 0
            )
        }
        return hit?["album", "cover_xl"].string.flatMap(URL.init(string:))
    }

    /// The song's own cover, larger. A video borrows the cover of the song it shows.
    private func youTubeMusic(_ track: Track, _ song: SongIdentity, _ isVideo: Bool) async throws -> URL? {
        var cover = track.artworkURL
        if isVideo {
            let row = ImportedRow(title: track.title, artist: song.artist)
            let songs = try await catalog.search(query(song), scope: .songs).tracks
            cover = SongFinder.best(songs, for: row)?.artworkURL
        }
        return cover.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "=w544-h544-", with: "=w1200-h1200-")) }
    }

    private func query(_ song: SongIdentity) -> String { SongMatcher.queries(for: song).first ?? song.title }

    private func json(_ address: String, _ query: [String: String]) async throws -> JSONNode {
        JSONNode(try await LyricsRequest.data(from: address, query, fetch) ?? Data())
    }
}
