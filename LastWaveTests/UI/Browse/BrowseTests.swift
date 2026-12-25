import Foundation
import SwiftUI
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
        #expect(SongTotals.count(1) == "1 song")
        #expect(SongTotals.length(of: [track(nil)]) == nil)
        #expect(SongTotals.length(of: [track(3_600), track(nil), track(720)]) == "1 hour, 12 minutes")
    }

    @Test func radioStartsFromALikedSongElseTheLastPlayed() {
        let entry = HistoryEntry(id: UUID(), track: DemoContent.tracks[5], playedAt: .now)
        #expect(InfiniteRadio.seeds(liked: [], history: [], on: .now).isEmpty)
        #expect(InfiniteRadio.seeds(liked: [], history: [entry], on: .now) == [entry.track])
        let liked = Array(DemoContent.tracks.prefix(3))
        let days = (0..<3).compactMap { InfiniteRadio.seeds(liked: liked, history: [entry], on: Date(timeIntervalSinceNow: Double($0) * 86_400)).first }
        #expect(Set(days) == Set(liked))
    }

    @Test func radioShowsThreeCoversAndPlaysTheirSongs() {
        func song(_ id: String, cover: String) -> Track { Track(id: id, title: id, artists: [], artworkURL: URL(string: "https://example.com/\(cover)")) }
        let twins = [song("a", cover: "1"), song("b", cover: "1"), song("c", cover: "2"), song("d", cover: "3"), song("e", cover: "4")]
        let history = twins.map { HistoryEntry(id: UUID(), track: $0, playedAt: .now) }
        let seeds = InfiniteRadio.seeds(liked: [], history: history, on: .now)
        #expect(seeds.map(\.id) == ["a", "c", "d"])

        let radio = ["1", "c", "2", "3", "4", "5", "6", "7"].map { song($0, cover: $0) }
        #expect(InfiniteRadio.station(seeds: seeds, radio: radio).map(\.id) == ["a", "1", "2", "3", "c", "4", "5", "6", "d", "7"])
        #expect(InfiniteRadio.station(seeds: seeds, radio: []).map(\.id) == ["a", "c", "d"])
    }

    @Test func initialsComeFromTheFirstAndLastName() {
        #expect(ProfilePicture.initials(of: " mira  de la vale ") == "MV")
        #expect(ProfilePicture.initials(of: "Mira") == "M")
        #expect(ProfilePicture.initials(of: " 🌊 ") == nil)
    }

    @Test func aProfilePhotoIsMadeSmall() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 3_000, height: 1_500), format: format).jpegData(withCompressionQuality: 0.9) {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 3_000, height: 1_500))
        }
        let photo = try #require(ProfilePhoto.shrink(large).flatMap { UIImage(data: $0) })
        #expect(photo.size == CGSize(width: 512, height: 256))
        #expect(ProfilePhoto.shrink(Data("no photo".utf8)) == nil)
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

/// Every text on a cover's colours keeps its contrast, whatever the cover.
@MainActor
struct CoverTintTests {
    nonisolated private static let covers: [Color.Resolved] = [
        Color.Resolved(red: 1, green: 1, blue: 1), Color.Resolved(red: 0, green: 0, blue: 0), Color.Resolved(red: 1, green: 0.95, blue: 0),
        Color.Resolved(red: 0, green: 0.1, blue: 1), Color.Resolved(red: 1, green: 0, blue: 0.2), Color.Resolved(red: 0, green: 1, blue: 0.4),
    ]

    @Test(arguments: [ColorScheme.dark, .light], Self.covers)
    func textIsReadable(scheme: ColorScheme, cover: Color.Resolved) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let tint = CoverTint(palette: ArtworkPalette(dominant: [cover]), scheme: scheme)
        let ink: Float = scheme == .dark ? 1 : 0

        for surface in [tint.page, tint.card] + tint.field {
            let base = surface.resolve(in: environment)
            #expect(contrast(mix(base, ink, 0.7), base) >= 4.5)
        }
        for surface in tint.poster {
            let base = surface.resolve(in: environment)
            #expect(contrast(mix(base, 1, 0.8), base) >= 4.5)
        }
        // Marks on a card, and the name of the winner's step on them.
        let accent = tint.accent.resolve(in: environment)
        #expect(contrast(accent, Color.waveCard.resolve(in: environment)) >= 3)
        #expect(contrast(Color.waveOnAccent.resolve(in: environment), accent) >= 4.5)
        // The name lies over what is left of the cover there.
        let page = tint.page.resolve(in: environment)
        let share = Float(CoverTint.coverBehindName)
        let behind = Color.Resolved(
            red: cover.red * share + page.red * (1 - share), green: cover.green * share + page.green * (1 - share),
            blue: cover.blue * share + page.blue * (1 - share)
        )
        #expect(contrast(mix(behind, ink, 1), behind) >= 3)
    }

    private func mix(_ base: Color.Resolved, _ ink: Float, _ share: Float) -> Color.Resolved {
        Color.Resolved(
            red: base.red * (1 - share) + ink * share, green: base.green * (1 - share) + ink * share, blue: base.blue * (1 - share) + ink * share
        )
    }

    private func contrast(_ one: Color.Resolved, _ other: Color.Resolved) -> Float {
        (max(one.luminance, other.luminance) + 0.05) / (min(one.luminance, other.luminance) + 0.05)
    }
}
