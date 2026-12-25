import Foundation
import Testing
@testable import LastWave

struct SyncMergeTests {
    private func merge(_ local: [String], _ remote: Set<String>, known: Set<String> = [], sent: Set<String> = [], isReliable: Bool = true) -> SyncMerge {
        SyncMerge(local: local, remote: remote, memory: .init(known: known, sent: sent), isRemoteReliable: isReliable)
    }

    @Test func theFirstSyncOnlyAdds() {
        let result = merge(["a", "b"], ["b", "c"])
        #expect(result.addHere == ["c"] && result.addThere == ["a"])
        #expect(result.removeHere.isEmpty && result.removeThere.isEmpty)
        #expect(result.memory == .init(known: ["b", "c"], sent: ["a"]))
    }

    @Test func removalsFollowOnTheOtherSide() {
        let result = merge(["a", "b"], ["b", "c"], known: ["a", "b", "c"])
        #expect(result.removeHere == ["a"] && result.removeThere == ["c"])
        #expect(result.addHere.isEmpty && result.addThere.isEmpty)
        #expect(result.memory.all == ["b"])
    }

    @Test func aSongThatWasSentButNeverShowedUpIsKept() {
        let result = merge(["a"], ["b"], known: ["b"], sent: ["a"])
        #expect(result.removeHere.isEmpty && result.addThere.isEmpty)
        #expect(result.memory.sent == ["a"])
    }

    @Test func aSentSongRemovedHereDoesNotComeBack() {
        let result = merge([], ["a"], sent: ["a"])
        #expect(result.removeThere == ["a"] && result.addHere.isEmpty)
    }

    @Test(arguments: [(Set<String>(), true), (Set(["a"]), false)] as [(Set<String>, Bool)])
    func doubtfulAnswersRemoveNothing(remote: Set<String>, isReliable: Bool) {
        let result = merge(["a", "b"], remote, known: ["a", "b"], isReliable: isReliable)
        #expect(result.removeHere.isEmpty && result.addThere.isEmpty)
        #expect(result.memory.known == ["a", "b"])
    }
}

@MainActor
struct LibrarySyncTests {
    private let folder = temporaryFolder()
    private let server: FakeAccount
    private let library: LibraryStore
    private let accounts: AccountStore
    private let preferences: UserDefaults

    init() async throws {
        server = FakeAccount()
        preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
        library = LibraryStore(folder: folder)
        accounts = AccountStore(storage: memoryStorage(), tube: server.tube)
        try await accounts.connect(.youTube, cookies: "SAPISID=a; SID=b")
    }

    private func track(_ id: String) -> Track { stubTrack("Song \(id)", by: "Artist", id: id) }
    private func ids(_ playlist: UserPlaylist?) -> [String]? { playlist?.tracks.map(\.id) }

    /// Changes are only picked up by `sync`, never on their own.
    private func makeSync() -> LibrarySync {
        LibrarySync(accounts: accounts, library: library, file: folder.appending(path: "sync.json"), preferences: preferences, settleTime: .seconds(1_000))
    }

    private func turnOn() async {
        let sync = makeSync()
        sync.setOn(true)
        await sync.finish()
    }

    /// What is on YouTube Music now.
    private var there: FakeAccount.State { server.state.withLock { $0 } }

    /// Like opening the app much later.
    private func syncAgain() async -> LibrarySync {
        let file = folder.appending(path: "sync.json")
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? text.replacing(/"lastSync":[0-9.]+/, with: #""lastSync":0"#).write(to: file, atomically: true, encoding: .utf8)
        let sync = makeSync()
        sync.refresh()
        await sync.finish()
        return sync
    }

    @Test func bothSidesEndUpTheSameAndStayQuiet() async {
        server.state.withLock {
            $0.liked = ["r2", "r1"]
            $0.playlists = ["PLown": .init(title: "Theirs", songs: ["x"]), "PLother": .init(title: "Somebody's", songs: ["y"], isOwn: false)]
        }
        library.setLiked(track("l1"), true)
        library.createPlaylist(named: "Mine", tracks: [track("p"), track("q")])
        let sync = makeSync()
        #expect(!sync.isOn)
        sync.setOn(true)
        await sync.finish()
        #expect(sync.problem == nil)
        #expect(library.liked.map(\.id) == ["r2", "r1", "l1"])
        #expect(Set(library.playlists.map(\.name)) == ["Mine", "Theirs"])
        #expect(Set(there.liked) == ["l1", "r1", "r2"])
        let mine = there.playlists.values.first { $0.title == "Mine" }
        #expect(mine?.songs == ["p", "q"])

        let writes = there.writes
        let again = await syncAgain()
        #expect(again.problem == nil)
        #expect(there.writes == writes)
        #expect(library.liked.count == 3 && library.playlists.count == 2)
    }

    @Test func laterChangesGoBothWays() async {
        server.state.withLock {
            $0.liked = ["a", "b"]
            $0.playlists = ["PLone": .init(title: "One", songs: ["x", "y"])]
        }
        await turnOn()
        let first = await syncAgain()
        #expect(first.isOn)
        let id = library.playlists[0].id

        library.setLiked(track("a"), false)
        library.renamePlaylist(id, to: "Renamed")
        library.removeTracks(at: [0], from: id)
        server.state.withLock {
            $0.liked = ["c", "a"]
            $0.playlists["PLone"]?.songs = ["x", "y", "z"]
        }
        _ = await syncAgain()
        #expect(library.liked.map(\.id) == ["c"])
        #expect(library.playlists[0].name == "Renamed")
        #expect(ids(library.playlists[0]) == ["y", "z"])
        #expect(there.liked == ["c"])
        #expect(there.playlists["PLone"]?.title == "Renamed")
        #expect(there.playlists["PLone"]?.songs == ["y", "z"])
    }

    @Test func deletedPlaylistsStayOnTheOtherSide() async {
        server.state.withLock { $0.playlists = ["PLa": .init(title: "A", songs: ["x"]), "PLb": .init(title: "B", songs: ["y"])] }
        await turnOn()
        _ = await syncAgain()
        library.playlists.filter { $0.name == "A" }.forEach { library.deletePlaylist($0.id) }
        server.state.withLock { $0.playlists["PLb"] = nil }
        _ = await syncAgain()
        _ = await syncAgain()
        #expect(library.playlists.map(\.name) == ["B"])
        #expect(Array(there.playlists.keys) == ["PLa"])
    }

    @Test func aSongYouTubeRefusesDoesNotStopTheRest() async {
        server.state.withLock { $0.refused = ["bad"] }
        for id in ["a", "bad", "b"] { library.setLiked(track(id), true) }
        library.createPlaylist(named: "Mine", tracks: [track("a"), track("bad"), track("b")])
        await turnOn()
        let sync = await syncAgain()
        #expect(sync.problem == nil)
        #expect(library.liked.count == 3 && library.playlists[0].tracks.count == 3)
        #expect(there.liked == ["b", "a"])
        #expect(there.playlists.values.first?.songs == ["a", "b"])
    }

    @Test func anExpiredLoginChangesNothing() async {
        server.state.withLock { $0.liked = ["a"] }
        await turnOn()
        _ = await syncAgain()
        server.state.withLock { $0.isSignedOut = true }
        let sync = await syncAgain()
        #expect(sync.problem != nil)
        #expect(accounts.account(for: .youTube)?.isExpired == true)
        #expect(library.liked.map(\.id) == ["a"])
    }

    @Test func likedSongsOpenOnlyWithTheLogin() async throws {
        server.state.withLock { $0.liked = ["a", "b"] }
        let playlist = try await YouTubeCatalog(tube: server.tube, listener: accounts.session).playlist(id: "LM")
        #expect(playlist.tracks.map(\.id) == ["a", "b"])
        await #expect(throws: (any Error).self) { try await YouTubeCatalog(tube: server.tube).playlist(id: "LM") }
    }

    @Test func aConnectedAccountSyncsUnlessTheUserTurnedItOff() async {
        let sync = makeSync()
        sync.refresh()
        await sync.finish()
        #expect(sync.isOn && sync.lastSync != nil)
        sync.setOn(false)
        let next = makeSync()
        next.refresh()
        #expect(!next.isOn)
    }

    @Test func anotherAccountTurnsTheSyncOff() async {
        let sync = makeSync()
        sync.setOn(true)
        await sync.finish()
        accounts.select(YouTubeChannel(name: "Brand", pageID: "42", userIndex: 0, isActive: false))
        #expect(!sync.isOn)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "sync.json").path()))
    }
}
