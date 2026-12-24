import Foundation
import Testing
@testable import LastWave

@MainActor
struct LibraryStoreTests {
    private let folder = temporaryFolder()

    private func reopened(_ store: LibraryStore) async -> LibraryStore {
        await store.finishWriting()
        return LibraryStore(folder: folder)
    }

    private func track(_ id: String) -> Track { stubTrack("Song \(id)", by: "Artist", id: id) }

    @Test func everythingIsThereAfterARelaunch() async {
        let store = LibraryStore(folder: folder)
        store.setLiked(track("a"), true)
        store.setLiked(track("b"), true)
        store.setLiked(track("c"), true)
        store.setLiked(track("b"), false)
        let album = CatalogItem.album(AlbumSummary(id: "al", title: "Album", artists: []))
        let artist = CatalogItem.artist(ArtistSummary(id: "ar", name: "Artist"))
        store.setSaved(album, true)
        store.setSaved(artist, true)
        store.setSaved(artist, false)
        #expect(store.isLiked("a") && !store.isLiked("b"))

        let again = await reopened(store)
        #expect(again.liked.map(\.id) == ["c", "a"])
        #expect(again.isLiked("a") && !again.isLiked("b"))
        #expect(again.isSaved(album) && !again.isSaved(artist))
    }

    @Test func playlistEditsAreSaved() async {
        let store = LibraryStore(folder: folder)
        let old = store.createPlaylist(named: "Old", tracks: [track("a"), track("b")])
        let new = store.createPlaylist(named: "New", tracks: [])
        let gone = store.createPlaylist(named: "Gone", tracks: [])
        store.add([track("c"), track("d")], to: old.id)
        store.moveTracks(in: old.id, fromOffsets: [0], toOffset: 3)
        store.removeTracks(at: [3], from: old.id)
        store.renamePlaylist(old.id, to: "Renamed")
        store.deletePlaylist(gone.id)

        let again = await reopened(store)
        #expect(again.playlists.map(\.id) == [new.id, old.id])
        #expect(again.playlists.last?.name == "Renamed")
        #expect(again.playlists.last?.tracks.map(\.id) == ["b", "c", "a"])
    }

    @Test func historyJoinsRepeatsAndIsCapped() async {
        let store = LibraryStore(folder: folder)
        store.recordPlay(track("a"))
        store.recordPlay(track("a"))
        #expect(store.history.count == 1)
        store.recordPlay(track("b"))
        store.recordPlay(track("a"))
        #expect(store.history.map(\.track.id) == ["a", "b", "a"])
        for index in 0..<1_000 { store.recordPlay(track("n\(index)")) }
        #expect(store.history.count == 1_000)
        let again = await reopened(store)
        #expect(again.history == store.history)
        again.clearHistory()
        #expect(await reopened(again).history.isEmpty)
    }

    @Test func recentSearchesAreUniqueAndCapped() async {
        let store = LibraryStore(folder: folder)
        for index in 0..<25 { store.recordSearch("query \(index)") }
        store.recordSearch(" Query 20 ")
        store.recordSearch("   ")
        #expect(store.recentSearches.count == 20)
        #expect(store.recentSearches.prefix(2) == ["Query 20", "query 24"])
        #expect(await reopened(store).recentSearches == store.recentSearches)
    }

    @Test func aDamagedLibraryIsKeptAside() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let garbage = Data(repeating: 0x5A, count: 8_192)
        try garbage.write(to: folder.appending(path: "Library.store"))
        let store = LibraryStore(folder: folder)
        store.setLiked(track("a"), true)
        #expect(await reopened(store).liked.count == 1)
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("Library-damaged-") && $0.pathExtension == "store" }
        #expect(try Data(contentsOf: #require(kept)) == garbage)
    }
}
