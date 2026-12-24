import Foundation
import Testing
@testable import LastWave

/// Holds every search until told to answer, and like a slow server takes no notice of cancelled requests.
@MainActor
private final class SlowCatalog: MusicCatalog {
    var pages: [String?: HomePage] = [:]
    private(set) var asked: [String] = []
    private var held: [String: CheckedContinuation<Void, Never>] = [:]

    func waitUntilAsked(_ request: String) async {
        while held[request] == nil { await Task.yield() }
    }

    func answer(_ request: String) { held.removeValue(forKey: request)?.resume() }

    private func hold(_ request: String) async {
        asked.append(request)
        await withCheckedContinuation { held[request] = $0 }
    }

    func search(_ query: String, scope: SearchScope) async throws -> SearchResults {
        await hold("\(scope) \(query)")
        return SearchResults(tracks: [Track(id: query, title: query, artists: [])])
    }

    func suggestions(for query: String) async throws -> [String] {
        await hold("suggest \(query)")
        return [query, query, "\(query) live"]
    }

    func home(continuation: String?) async throws -> HomePage {
        if continuation != nil { await hold("home") }
        return pages[continuation] ?? HomePage(shelves: [])
    }

    func album(id: String) async throws -> AlbumDetail { throw LastWaveError.notFound("") }
    func artist(id: String) async throws -> ArtistDetail { throw LastWaveError.notFound("") }
    func playlist(id: String) async throws -> PlaylistDetail { throw LastWaveError.notFound("") }
    func radio(for track: Track) async throws -> [Track] { [] }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SearchModelTests {
    private let catalog = SlowCatalog()

    @Test func anOldAnswerNeverReplacesANewerOne() async {
        let model = SearchModel(catalog: catalog)
        model.submit("old")
        await catalog.waitUntilAsked("all old")
        let old = model.request
        model.submit(" new ")
        await catalog.waitUntilAsked("all new")
        catalog.answer("all new")
        await model.request?.value
        catalog.answer("all old")
        await old?.value
        #expect(model.submitted == "new")
        #expect(model.results[.all]?.tracks.map(\.id) == ["new"])
    }

    @Test func leavingAScopeDropsItsAnswerAndComingBackAsksAgain() async {
        let model = SearchModel(catalog: catalog)
        model.submit("sea")
        await catalog.waitUntilAsked("all sea")
        let first = model.request
        model.select(.albums)
        await catalog.waitUntilAsked("albums sea")
        catalog.answer("all sea")
        await first?.value
        #expect(model.results.isEmpty)
        catalog.answer("albums sea")
        await model.request?.value
        model.select(.all)
        await catalog.waitUntilAsked("all sea")
        #expect(catalog.asked == ["all sea", "albums sea", "all sea"])
        catalog.answer("all sea")
    }

    @Test func typingAsksOnceForTheLastText() async {
        let model = SearchModel(catalog: catalog, debounce: .milliseconds(20))
        model.edit("m")
        model.edit("mi")
        model.edit("mir")
        await catalog.waitUntilAsked("suggest mir")
        catalog.answer("suggest mir")
        await model.request?.value
        #expect(catalog.asked == ["suggest mir"])
        #expect(model.suggestions == ["mir", "mir live"])
    }

    @Test func lateSuggestionsDoNotDisturbResults() async {
        let model = SearchModel(catalog: catalog, debounce: .zero)
        model.edit("mira")
        await catalog.waitUntilAsked("suggest mira")
        let suggesting = model.request
        model.submit("mira")
        // The search field reports the same text again after a submit.
        model.edit("mira")
        catalog.answer("suggest mira")
        await suggesting?.value
        #expect(model.submitted == "mira")
        #expect(model.suggestions.isEmpty)
        await catalog.waitUntilAsked("all mira")
        catalog.answer("all mira")
        await model.request?.value
        #expect(model.results[.all] != nil)

        model.edit("")
        #expect(model.submitted == nil)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct HomeModelTests {
    private let catalog = SlowCatalog()

    private func page(_ ids: [String], next: String?) -> HomePage {
        HomePage(shelves: ids.map { Shelf(id: $0, title: $0, style: .songs, items: DemoContent.tracks.map(CatalogItem.track)) }, continuation: next)
    }

    @Test func pagesAddNewShelvesOnlyAndALoopEnds() async {
        catalog.pages["1"] = page(["b", "c"], next: "1")
        let model = HomeModel(page: page(["a", "b", "b"], next: "1"), catalog: catalog)
        #expect(model.shelves.map(\.id) == ["a", "b"])
        let loading = Task { await model.loadMore() }
        await catalog.waitUntilAsked("home")
        catalog.answer("home")
        await loading.value
        #expect(model.shelves.map(\.id) == ["a", "b", "c"])
        #expect(model.continuation == nil)
    }

    @Test func refreshingDropsAPageThatWasOnItsWay() async {
        catalog.pages[nil] = page(["new"], next: "2")
        catalog.pages["1"] = page(["late"], next: nil)
        let model = HomeModel(page: page(["a"], next: "1"), catalog: catalog)
        let loading = Task { await model.loadMore() }
        await catalog.waitUntilAsked("home")
        await model.refresh()
        catalog.answer("home")
        await loading.value
        #expect(model.shelves.map(\.id) == ["new"])
        #expect(model.continuation == "2")
    }
}

@MainActor
struct BrowseLogicTests {
    @Test func shuffleStartsInsideTheListWithShuffleOn() {
        let player = DemoPlayer()
        player.play(Array(DemoContent.tracks.prefix(3)), shuffled: true)
        #expect(player.isShuffled)
        #expect(player.current != nil)
        player.play(DemoContent.tracks, shuffled: false)
        #expect(!player.isShuffled)
        #expect(player.currentIndex == 0)
    }

    @Test func downloadProgressOfAList() {
        #expect(DownloadProgress(of: []) == .incomplete)
        #expect(DownloadProgress(of: [.done(bytes: 1), nil]) == .incomplete)
        #expect(DownloadProgress(of: [.done(bytes: 1), .failed("x")]) == .incomplete)
        #expect(DownloadProgress(of: [.done(bytes: 1), .downloading(0.5)]) == .running)
        #expect(DownloadProgress(of: [.done(bytes: 1), .done(bytes: 2)]) == .done)
    }

    @Test func totals() {
        func track(_ duration: TimeInterval?) -> Track { Track(id: "", title: "", artists: [], duration: duration) }
        #expect(SongTotals.text(for: [track(nil)]) == "1 song")
        #expect(SongTotals.text(for: [track(3_600), track(720)]) == "2 songs, 1 hour, 12 minutes")
    }

    @Test func captions() {
        let artist = ArtistRef(id: "a", name: "Mira Vale")
        let album = CatalogItem.album(AlbumSummary(id: "1", title: "Slow Harbour", artists: [artist], year: "2026"))
        #expect(album.caption() == "Mira Vale")
        #expect(album.caption(on: "a") == "2026")
        #expect(album.labelledCaption == "Album · Mira Vale")
        #expect(CatalogItem.playlist(PlaylistSummary(id: "1", title: "", subtitle: "Playlist • 9 songs")).labelledCaption == "Playlist • 9 songs")
        #expect(CatalogItem.artist(ArtistSummary(id: "1", name: "")).labelledCaption == "Artist")
    }
}
