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

    private func found(_ address: String) -> CoverFinder.Answer? { URL(string: address).map { .found($0) } }

    @Test func appleComesFirstAndTheKaraokeVersionNever() async throws {
        let stub = ServiceStub { _ in .init(body: """
        {"results":[
        {"trackName":"Joota Japani (Karaoke Version)","artistName":"Backing Business","collectionName":"Perfect Karaoke, Vol. 1",
        "trackTimeMillis":155000,"artworkUrl100":"https://a.test/wrong/100x100bb.jpg"},
        {"trackName":"Joota Japani","artistName":"KR$NA, Mukesh, Shankar - Jaikishan","collectionName":"Joota Japani - Single",
        "trackTimeMillis":155000,"artworkUrl100":"https://a.test/right/100x100bb.jpg"}]}
        """) }
        let finder = CoverFinder(catalog: SongCatalog(), fetch: stub.fetch)
        #expect(try await finder.cover(for: video()) == found("https://a.test/right/1200x1200bb.jpg"))
    }

    @Test func deezerHelpsOutWhenAppleHasNothing() async throws {
        let stub = ServiceStub { request in
            guard request.url?.host() == "api.deezer.com" else { return .init(body: #"{"results":[]}"#) }
            return .init(body: #"{"data":[{"title":"Joota Japani","duration":155,"artist":{"name":"KR$NA"},"album":{"title":"X","cover_xl":"https://d.test/xl.jpg"}}]}"#)
        }
        #expect(try await CoverFinder(catalog: SongCatalog(), fetch: stub.fetch).cover(for: video()) == found("https://d.test/xl.jpg"))
    }

    @Test func youTubeMusicIsLast() async throws {
        let nobody = ServiceStub { _ in .init(status: 404) }
        var song = stubTrack("Joota Japani", by: "KR$NA", duration: 155, id: "song1234567")
        song.artworkURL = URL(string: "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj")
        let large = found("https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj")
        #expect(try await CoverFinder(catalog: SongCatalog(songs: [song]), fetch: nobody.fetch).cover(for: video()) == large)
        #expect(try await CoverFinder(catalog: SongCatalog(), fetch: nobody.fetch).cover(for: song) == large)
        // Nobody knows it: the video keeps its frame.
        #expect(try await CoverFinder(catalog: SongCatalog(), fetch: nobody.fetch).cover(for: video()) == .unknown)
    }

    @Test func appleIsLeftAloneAfterItRefuses() async throws {
        let stub = ServiceStub { .init(status: $0.url?.host() == "itunes.apple.com" ? 403 : 404) }
        let finder = CoverFinder(catalog: SongCatalog(), fetch: stub.fetch)
        for _ in 0..<2 { await #expect(throws: (any Error).self) { try await finder.cover(for: video()) } }
        #expect(stub.requests(to: "search").filter { $0.url?.host() == "itunes.apple.com" }.count == 1)
    }

    @MainActor
    @Test func listsShowTheSquareCoverAndRememberIt() async throws {
        let file = temporaryFolder().appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: file) }
        let stub = ServiceStub { _ in .init(body: """
        {"results":[{"trackName":"Joota Japani","artistName":"KR$NA","trackTimeMillis":155000,"artworkUrl100":"https://a.test/100x100bb.jpg"}]}
        """) }
        let store = CoverStore(finder: CoverFinder(catalog: SongCatalog(), fetch: stub.fetch), file: file)
        let track = video()
        let square = URL(string: "https://a.test/1200x1200bb.jpg")
        #expect(store.square(for: track.artworkURL) == track.artworkURL)

        await store.lookUp(track)
        #expect(store.square(for: track.artworkURL) == square)
        // Pictures that are square already stay as they are.
        let other = URL(string: "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj")
        #expect(store.square(for: other, of: track.id) == other)

        await store.lookUp(track)
        #expect(stub.requests(to: "search").count == 1)
        #expect(await becomesTrue { FileManager.default.fileExists(atPath: file.path()) })
        let reopened = CoverStore(finder: CoverFinder(catalog: SongCatalog(), fetch: stub.fetch), file: file)
        #expect(reopened.square(for: track.artworkURL) == square)
    }
}
