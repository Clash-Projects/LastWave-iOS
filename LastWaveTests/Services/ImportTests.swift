import Foundation
import Synchronization
import Testing
@testable import LastWave

struct PlaylistFileTests {
    private func rows(_ text: String) throws -> [ImportedRow] { try PlaylistFile.parse(Data(text.utf8), name: "List").rows }

    @Test func spotifyExportsAreRead() throws {
        let text = "\u{feff}Track URI,Track Name,Album Name,Artist Name(s),Track Duration (ms)\r\n"
            + "spotify:track:1,\"Hello, \"\"World\"\"\",Album,\"One, Two\",215000\r\nspotify:track:2,Zweites,,Drei,61000\r\n"
        #expect(try rows(text) == [
            ImportedRow(title: "Hello, \"World\"", artist: "One, Two", album: "Album", duration: 215),
            ImportedRow(title: "Zweites", artist: "Drei", duration: 61),
        ])
    }

    @Test func otherSeparatorsAndColumnNamesWork() throws {
        #expect(try rows("Artist;Title;Time\nA;Song;3:05\nB;Other;4:10") == [
            ImportedRow(title: "Song", artist: "A", duration: 185), ImportedRow(title: "Other", artist: "B", duration: 250),
        ])
        #expect(try rows("Title,URL\nSong,https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=x").first?.videoID == "dQw4w9WgXcQ")
    }

    @Test func plainLinesAreRead() throws {
        #expect(try rows("1. Artist - Song, with a comma\n2. Other – Second\nOnly a title") == [
            ImportedRow(title: "Song, with a comma", artist: "Artist"), ImportedRow(title: "Second", artist: "Other"),
            ImportedRow(title: "Only a title", artist: ""),
        ])
    }

    @Test func m3uIsRead() throws {
        let text = "#EXTM3U\n#PLAYLIST:Road Trip\n#EXTINF:215,Artist - Song\n/Music/x.mp3\nC:\\Music\\Other%20One - Tune.flac\n"
            + "#EXTINF:-1,Third - Video\nhttps://youtu.be/dQw4w9WgXcQ\n"
        let list = try PlaylistFile.parse(Data(text.utf8), name: "file")
        #expect(list.title == "Road Trip")
        #expect(list.rows == [
            ImportedRow(title: "Song", artist: "Artist", duration: 215), ImportedRow(title: "Tune", artist: "Other One"),
            ImportedRow(title: "Video", artist: "Third", videoID: "dQw4w9WgXcQ"),
        ])
    }

    @Test func otherFilesAreRefused() {
        #expect(throws: LastWaveError.self) { try PlaylistFile.parse(Data([0x89, 0, 1, 2]), name: "x") }
        #expect(throws: LastWaveError.self) { try PlaylistFile.parse(Data(" \n\n".utf8), name: "x") }
    }
}

struct PlaylistLinkTests {
    @Test(arguments: [
        ("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc", PlaylistLink.spotify(id: "37i9dQZF1DXcBWIGoYBM5M")),
        ("Listen: https://open.spotify.com/intl-de/playlist/37i9dQZF1DXcBWIGoYBM5M", .spotify(id: "37i9dQZF1DXcBWIGoYBM5M")),
        ("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M", .spotify(id: "37i9dQZF1DXcBWIGoYBM5M")),
        ("music.youtube.com/playlist?list=PLabc_-123", .youTube(id: "PLabc_-123")),
        ("https://youtu.be/dQw4w9WgXcQ?list=PLabc", .youTube(id: "PLabc")),
    ])
    func linksAreRecognised(text: String, link: PlaylistLink) { #expect(PlaylistLink(text) == link) }

    @Test(arguments: ["", "hello", "https://example.com/playlist/1", "https://evilopen.spotify.com.example.com/playlist/1", "https://open.spotify.com/track/1"])
    func othersAreNot(text: String) { #expect(PlaylistLink(text) == nil) }

    @Test func appleLinksKeepTheirAddress() {
        let address = "https://music.apple.com/us/playlist/todays-hits/pl.f4d106fed2bd41149aaacabb233eb5eb"
        #expect(PlaylistLink(address) == URL(string: address).map(PlaylistLink.appleMusic))
    }
}

struct PublicPlaylistTests {
    @Test func spotifysPageIsRead() throws {
        let page = #"""
            <html><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"name":"Hits","trackList":[
            {"uri":"spotify:track:1","title":"Song","subtitle":"One,\u00a0Two","duration":200000},{"uri":"spotify:episode:2","title":"Talk","subtitle":"X","duration":1}
            ]}}}}}}</script></html>
            """#
        let list = try PublicPlaylists.spotify(page: Data(page.utf8))
        #expect(list == ImportedList(title: "Hits", rows: [ImportedRow(title: "Song", artist: "One, Two", duration: 200)]))
    }

    @Test func applesPageIsRead() throws {
        let page = #"""
            <script id=schema:music-playlist type="application/ld+json">{"name":"Today\u2019s Hits"}</script>
            <script type="application/json" id="serialized-server-data">[{"data":{"sections":[{"items":[{"id":"header","title":"Today"}]},
            {"items":[{"id":"track-lockup - 1","title":"Song","artistName":"One","duration":200000}]}]}}]</script>
            """#
        let list = try PublicPlaylists.appleMusic(page: Data(page.utf8))
        #expect(list == ImportedList(title: "Today’s Hits", rows: [ImportedRow(title: "Song", artist: "One", duration: 200)]))
    }

    @Test func privatePlaylistsSaySo() {
        #expect(throws: LastWaveError.self) { try PublicPlaylists.spotify(page: Data("<html></html>".utf8)) }
    }
}

/// Finds the songs it was given, by title.
private struct ShelfCatalog: MusicCatalog {
    var songs: [Track] = []
    var isDown = false

    func search(_ query: String, scope: SearchScope) async throws -> SearchResults {
        if isDown { throw URLError(.notConnectedToInternet) }
        return SearchResults(tracks: scope == .songs ? songs.filter { query.localizedCaseInsensitiveContains($0.title) } : [])
    }
    func home(continuation: String?) async throws -> HomePage { HomePage(shelves: []) }
    func suggestions(for query: String) async throws -> [String] { [] }
    func album(id: String) async throws -> AlbumDetail { throw LastWaveError.notFound("") }
    func artist(id: String) async throws -> ArtistDetail { throw LastWaveError.notFound("") }
    func playlist(id: String) async throws -> PlaylistDetail {
        PlaylistDetail(summary: PlaylistSummary(id: id, title: "From YouTube"), tracks: songs)
    }
    func radio(for track: Track) async throws -> [Track] { [] }
}

@MainActor
struct PlaylistImporterTests {
    private let library = LibraryStore(folder: temporaryFolder())

    private func makeImporter(_ catalog: ShelfCatalog) -> PlaylistImporter {
        PlaylistImporter(catalog: catalog, library: library, accounts: AccountStore(storage: memoryStorage()))
    }

    private func file(_ text: String) throws -> URL {
        let folder = temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "My_List.csv")
        try Data(text.utf8).write(to: file)
        return file
    }

    @Test func aFileBecomesAPlaylistInItsOrder() async throws {
        let songs = [
            stubTrack("Second", by: "B", duration: 200, id: "2"), stubTrack("First", by: "A", duration: 100, id: "1"),
            stubTrack("Third", by: "Somebody Else", duration: 100, id: "3"),
        ]
        let importer = makeImporter(ShelfCatalog(songs: songs))
        importer.start(.file(try file("Title,Artist\nFirst,A\nThird,C\nSecond,B")))
        #expect(await becomesTrue { !importer.state.isRunning })
        let playlist = try #require(library.playlists.first)
        #expect(playlist.name == "My List")
        #expect(playlist.tracks.map(\.id) == ["1", "2"])
        #expect(importer.state == .finished(ImportResult(title: "My List", found: 2, missing: ["Third – C"], isCutShort: false, playlistID: playlist.id)))
    }

    @Test func aYouTubeLinkNeedsNoSearch() async throws {
        let importer = makeImporter(ShelfCatalog(songs: [stubTrack("First", by: "A")], isDown: true))
        importer.start(.link("https://music.youtube.com/playlist?list=PLabc"))
        #expect(await becomesTrue { !importer.state.isRunning })
        #expect(library.playlists.first?.name == "From YouTube")
    }

    @Test func nothingIsSavedWithoutAConnection() async throws {
        let importer = makeImporter(ShelfCatalog(isDown: true))
        importer.start(.file(try file("Title,Artist\nFirst,A\nSecond,B")))
        #expect(await becomesTrue { !importer.state.isRunning })
        guard case .failed = importer.state else { Issue.record("The import should have failed"); return }
        #expect(library.playlists.isEmpty)
    }
}

@MainActor
struct BackupTests {
    @Test func aBackupBringsEverythingBackAndRemovesNothing() async throws {
        let old = LibraryStore(folder: temporaryFolder())
        for id in ["a", "b"] { old.setLiked(stubTrack(id, by: "A", id: id), true) }
        let shared = old.createPlaylist(named: "List", tracks: [stubTrack("a", by: "A", id: "a")])
        old.setSaved(.album(AlbumSummary(id: "al", title: "Album", artists: [])), true)
        old.recordPlay(stubTrack("a", by: "A", id: "a"))
        let file = try JSONEncoder().encode(LibraryBackup(old))

        let folder = temporaryFolder()
        let new = LibraryStore(folder: folder)
        new.setLiked(stubTrack("c", by: "A", id: "c"), true)
        let mine = new.createPlaylist(named: "Mine", tracks: [])
        for _ in 0..<2 { new.merge(try LibraryBackup(data: file)) }
        await new.finishWriting()
        for store in [new, LibraryStore(folder: folder)] {
            #expect(store.liked.map(\.id) == ["b", "a", "c"])
            #expect(store.isLiked("a"))
            #expect(store.playlists.map(\.id) == [shared.id, mine.id])
            #expect(store.savedAlbums.map(\.id) == ["al"])
            #expect(store.history.count == 1)
        }

        new.removeTracks(at: [0], from: shared.id)
        new.merge(try LibraryBackup(data: file))
        #expect(new.playlists.first?.tracks.map(\.id) == ["a"])
    }

    @Test func otherFilesAreNoBackup() {
        #expect(throws: LastWaveError.self) { try LibraryBackup(data: Data("{}".utf8)) }
    }
}
