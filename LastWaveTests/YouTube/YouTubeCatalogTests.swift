import Foundation
import Testing
@testable import LastWave

struct YouTubeCatalogTests {
    private let daftPunk = ArtistRef(id: "UCRr1xG_2WIDs18a6cIiCxeA", name: "Daft Punk")

    @Test func homeSkipsUnknownShelvesAndContinues() async throws {
        let catalog = FakeYouTube.catalog(["FEmusic_home": "home", "HOME-2": "home-2"])
        let first = try await catalog.home(continuation: nil)
        #expect(first.shelves.map(\.title) == ["Brb, Being Nostalgic!", "Christmas Hits"])
        #expect(first.shelves[0].subtitle == "THROWBACK TO THE OG ERAS OF MUSIC")
        #expect(first.shelves[0].style == .cards)
        guard case .playlist(let playlist) = first.shelves[0].items[0] else { Issue.record("not a playlist"); return }
        #expect(playlist.id.hasPrefix("RDCLAK"))

        let token = try #require(first.continuation)
        let next = try await catalog.home(continuation: token)
        #expect(next.continuation == nil)
        #expect(next.shelves[0].style == .songs)
        guard case .track(let song) = next.shelves[0].items[0] else { Issue.record("not a song"); return }
        #expect(song.artists.map(\.name) == ["Mariah Carey"])
        #expect(song.album?.title == "Merry Christmas")
        #expect(song.artworkURL?.absoluteString.hasSuffix("=w544-h544-l90-rj") == true)
    }

    @Test func searchSortsEveryKind() async throws {
        let results = try await FakeYouTube.catalog(["search": "search-all"]).search("daft punk", scope: .all)
        guard case .artist(let top) = results.topResult else { Issue.record("top result is not the artist"); return }
        #expect(top.name == "Daft Punk")
        #expect(results.tracks.map(\.title) == ["Instant Crush (feat. Julian Casablancas)", "The Game of Love", "Veridis Quo"])
        // The rows under the artist's card name no artist.
        #expect(results.tracks.allSatisfy { $0.artists == [daftPunk] })
        #expect(results.tracks[0].duration == 338)
        #expect(results.albums.map(\.year) == ["2013"])
        #expect(results.albums.first?.artists == [daftPunk])
        #expect(results.artists.map(\.name) == ["The Weeknd"])
        #expect(results.playlists.map(\.title) == ["Presenting Daft Punk", "Daft Punk"])

        // One video; the podcast, the episode and the user profile are left out.
        #expect(results.videos.map(\.id) == ["K0HSD_i2DvA"])
        #expect(results.videos.first?.artworkURL?.host() == "i.ytimg.com")
    }

    @Test func songSearch() async throws {
        let results = try await FakeYouTube.catalog(["search": "search-songs"]).search("daft punk", scope: .songs)
        let song = try #require(results.tracks.dropFirst().first)
        #expect(song.id == "4D7u5KF7SP8")
        #expect(song.artists.map(\.name) == ["Daft Punk", "Pharrell Williams", "Nile Rodgers"])
        #expect(song.album?.title == "Random Access Memories")
        #expect(song.duration == 370)
        #expect(!song.isVideo)
    }

    @Test func suggestions() async throws {
        let words = try await FakeYouTube.catalog(["get_search_suggestions": "suggestions"]).suggestions(for: "daft p")
        #expect(words == ["daft punk", "daft punk instant crush", "daft punk veridis quo"])
    }

    @Test func albumRowsTakeWhatTheHeaderSays() async throws {
        let album = try await FakeYouTube.catalog(["MPREb_K8": "album"]).album(id: "MPREb_K8")
        #expect(album.summary.title == "Random Access Memories")
        #expect(album.summary.artists == [daftPunk])
        #expect(album.summary.year == "2013")
        #expect(album.description?.hasPrefix("Random Access Memories is the fourth") == true)
        #expect(album.tracks.map(\.title) == ["Give Life Back to Music", "The Game of Love"])
        let track = try #require(album.tracks.first)
        #expect(track.duration == 276)
        #expect(track.album == AlbumRef(id: "MPREb_K8", title: "Random Access Memories"))
        #expect(track.artworkURL == album.summary.artworkURL)
        #expect(!track.isVideo)
    }

    @Test func artistLoadsFullListsAndSurvivesOneThatFails() async throws {
        let artist = try await FakeYouTube.catalog([
            "UCRr1xG_2WIDs18a6cIiCxeA": "artist",
            "VLOLAK5uy_lNVBcjNtiCwq-n95uoxJ-Gd4vsfMkyZNs": "artist-songs",
            "MPADUCRr1xG_2WIDs18a6cIiCxeA|SINGLES": "artist-releases",
        ]).artist(id: "UCRr1xG_2WIDs18a6cIiCxeA")
        #expect(artist.summary.subtitle == "72.4M monthly audience")
        #expect(artist.topTracks.count == 3)
        #expect(artist.topTracks.first?.duration == 338)
        #expect(artist.shelves.map(\.title) == ["Albums", "Singles & EPs", "Videos", "Fans might also like"])
        // The albums list answers 404 here, so its preview stays.
        #expect(artist.shelves.map(\.items.count) == [2, 3, 2, 2])
        guard case .album(let single) = artist.shelves[1].items[0] else { Issue.record("not an album"); return }
        #expect(single.artists == [daftPunk])
        #expect(single.year == "2024")
    }

    @Test func playlistLoadsEveryPage() async throws {
        let playlist = try await FakeYouTube.catalog(["VLPL1": "playlist", "PLAYLIST-2": "playlist-2"]).playlist(id: "PL1")
        #expect(playlist.summary.id == "PL1")
        #expect(playlist.summary.subtitle == "Some Curator • 1K views • 6 tracks • 30 minutes")
        #expect(playlist.tracks.map(\.id) == ["4D7u5KF7SP8", "OWiVJMgms9E", "1STyaZA7-BY", "Ke9A6XV2H38"])
        #expect(playlist.tracks.map(\.isVideo) == [false, false, true, false])
    }

    @Test func playlistKeepsSongsWhenALaterPageFails() async throws {
        let playlist = try await FakeYouTube.catalog(["VLPL1": "playlist"]).playlist(id: "PL1")
        #expect(playlist.tracks.count == 2)
    }

    @Test func missingPlaylistThrows() async {
        await #expect(throws: LastWaveError.self) { try await FakeYouTube.catalog(["VLPL1": "suggestions"]).playlist(id: "PL1") }
    }

    @Test func radioLeavesOutTheSeed() async throws {
        let seed = Track(id: "4D7u5KF7SP8", title: "Get Lucky", artists: [])
        let queue = try await FakeYouTube.catalog(["next": "radio"]).radio(for: seed)
        #expect(queue.map(\.id) == ["dJqxQzxLbHM", "qPRNIHxLhmc"])
        #expect(queue.first?.artists.map(\.name) == ["Pharrell Williams"])
        #expect(queue.first?.duration != nil)
    }

    @Test(arguments: [("en_IN", "en", "IN"), ("pt_BR", "pt", "BR"), ("zh-Hant_TW", "zh-TW", "TW"), ("ru_RU", "ru", "US"), ("en_001", "en", "US")])
    func locale(_ identifier: String, _ language: String, _ region: String) {
        let (hl, gl) = InnerTube.languageAndRegion(for: Locale(identifier: identifier))
        #expect(hl == language)
        #expect(gl == region)
    }
}
