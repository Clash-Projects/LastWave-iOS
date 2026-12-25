import Foundation
import Testing
@testable import LastWave

@MainActor
struct HistorySyncTests {
    private let server = FakeAccount()
    private let library = LibraryStore(folder: temporaryFolder())
    private let accounts: AccountStore
    private let sync: HistorySync

    init() async throws {
        accounts = AccountStore(storage: memoryStorage(), tube: server.tube)
        try await accounts.connect(.youTube, cookies: "SAPISID=a; SID=b")
        let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
        sync = HistorySync(accounts: accounts, library: library, preferences: preferences, retryDelay: .milliseconds(1))
    }

    private func track(_ id: String) -> Track { stubTrack("Song \(id)", by: "Artist", id: id) }
    private var plays: [URL] { server.state.withLock { $0.plays } }
    private var here: [String] { library.history.map(\.track.id) }

    private func syncNow() async {
        sync.syncNow()
        await sync.finish()
        #expect(sync.problem == nil)
    }

    @Test func aPlayGoesToYouTubeOnce() async throws {
        server.state.withLock { $0.playAnswers = [503] }
        sync.report(Listen(track("abcdefghijk"), startedAt: .now, duration: 200))
        await sync.finish()
        #expect(plays.count == 2 && plays.first == plays.last)
        let query = try #require(plays.first.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems })
        #expect(query.filter { $0.name == "ver" }.map(\.value) == ["2"])
        #expect(query.contains(URLQueryItem(name: "docid", value: "abcdefghijk")))
        #expect(query.first { $0.name == "cpn" }?.value?.count == 16)
    }

    @Test func nothingIsSentWhenOffOrToOtherHosts() async {
        sync.setOn(false)
        sync.report(Listen(track("abcdefghijk"), startedAt: .now, duration: 200))
        await sync.finish()
        #expect(plays.isEmpty)
        #expect(YouTubeLibrary.playURL("https://youtube.com.example.org/playback") == nil)
        #expect(YouTubeLibrary.playURL("http://s.youtube.com/playback") == nil)
    }

    @Test func playsFromElsewhereComeInOnce() async {
        library.recordPlay(track("mine"))
        server.state.withLock { $0.history = [("Today", ["mine", "a"]), ("Yesterday", ["b", "a"]), ("This week", ["c"]), ("Someday", ["x"])] }
        await syncNow()
        #expect(here == ["mine", "a", "b", "a", "c"])
        await syncNow()
        #expect(here.count == 5)
    }

    @Test func aClearedHistoryStaysCleared() async {
        server.state.withLock { $0.history = [("Today", ["a"]), ("Yesterday", ["b"]), ("Last week", ["c"])] }
        await syncNow()
        sync.clear()
        await syncNow()
        #expect(here.isEmpty)
        server.state.withLock { $0.history[0].songs = ["new", "a"] }
        await syncNow()
        #expect(here == ["new"])
    }

    @Test func periodsHaveTheirDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func date(_ month: Int, _ day: Int, _ hour: Int = 0) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)))
        }
        let now = try date(12, 25, 15)
        func period(_ title: String) -> Range<Date>? { HistorySync.period(title, now: now, calendar: calendar)?.span }
        #expect(try period("Yesterday") == date(12, 24)..<date(12, 25))
        #expect(try period("November 2026") == date(11, 1)..<date(12, 1))
        #expect(try period("November") == date(11, 1)..<date(12, 1))
        #expect(try period("December") == date(12, 1)..<date(12, 24))
        #expect(period("Heute") == nil)
    }
}
