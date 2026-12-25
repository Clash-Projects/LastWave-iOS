import Foundation
import Testing
@testable import LastWave

private struct SongCatalog: MusicCatalog {
    var songs: [Track] = []
    func home(continuation: String?) async throws -> HomePage { HomePage(shelves: []) }
    func search(_ query: String, scope: SearchScope) async throws -> SearchResults {
        var results = SearchResults()
        if scope == .songs { results.tracks = songs }
        return results
    }
    func suggestions(for query: String) async throws -> [String] { [] }
    func album(id: String) async throws -> AlbumDetail { throw LastWaveError.notFound(id) }
    func artist(id: String) async throws -> ArtistDetail { throw LastWaveError.notFound(id) }
    func playlist(id: String) async throws -> PlaylistDetail { throw LastWaveError.notFound(id) }
    func radio(for track: Track) async throws -> [Track] { [] }
}

struct CoverTests {
    private func video() -> Track {
        var track = stubTrack("Joota Japani", by: "KR$NA ", duration: 201)
        track.isVideo = true
        track.artworkURL = URL(string: "https://i.ytimg.com/vi/abc123def45/mqdefault.jpg")
        return track
    }

    @Test func appleComesFirstAndTheKaraokeVersionNever() async throws {
        let stub = ServiceStub { _ in .init(body: """
        {"results":[
        {"trackName":"Joota Japani (Karaoke Version)","artistName":"Backing Business","collectionName":"Perfect Karaoke, Vol. 1",
        "trackTimeMillis":155000,"artworkUrl100":"https://a.test/wrong/100x100bb.jpg"},
        {"trackName":"Joota Japani","artistName":"KR$NA, Mukesh, Shankar - Jaikishan","collectionName":"Joota Japani - Single",
        "trackTimeMillis":155000,"artworkUrl100":"https://a.test/right/100x100bb.jpg"}]}
        """) }
        let finder = CoverFinder(catalog: SongCatalog(), fetch: stub.fetch)
        #expect(await finder.cover(for: video())?.absoluteString == "https://a.test/right/1200x1200bb.jpg")
        #expect(await finder.cover(for: video()) != nil)
        #expect(stub.requests(to: "search").count == 1)
    }

    @Test func deezerHelpsOutWhenAppleHasNothing() async throws {
        let stub = ServiceStub { request in
            guard request.url?.host() == "api.deezer.com" else { return .init(body: #"{"results":[]}"#) }
            return .init(body: #"{"data":[{"title":"Joota Japani","duration":155,"artist":{"name":"KR$NA"},"album":{"title":"X","cover_xl":"https://d.test/xl.jpg"}}]}"#)
        }
        #expect(await CoverFinder(catalog: SongCatalog(), fetch: stub.fetch).cover(for: video())?.absoluteString == "https://d.test/xl.jpg")
    }

    @Test func youTubeMusicIsLast() async throws {
        let nobody = ServiceStub { _ in .init(status: 500) }
        var song = stubTrack("Joota Japani", by: "KR$NA", duration: 155, id: "song1234567")
        song.artworkURL = URL(string: "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj")
        let large = "https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj"
        #expect(await CoverFinder(catalog: SongCatalog(songs: [song]), fetch: nobody.fetch).cover(for: video())?.absoluteString == large)
        #expect(await CoverFinder(catalog: SongCatalog(), fetch: nobody.fetch).cover(for: song)?.absoluteString == large)
        // Nobody knows it: the video keeps its frame.
        #expect(await CoverFinder(catalog: SongCatalog(), fetch: nobody.fetch).cover(for: video()) == nil)
    }
}
