import Foundation
import Observation
import Testing
@testable import LastWave

struct ListeningStatsTests {
    private func calendar(_ zone: String = "Europe/Berlin", firstWeekday: Int = 2) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    /// "2026-03-29 14:30" on the clocks of that calendar.
    private func date(_ text: String, _ calendar: Calendar) throws -> Date {
        let parts = text.split { !$0.isNumber }.compactMap { Int($0) }
        return try #require(calendar.date(from: DateComponents(
            year: parts[0], month: parts[1], day: parts[2], hour: parts.count > 3 ? parts[3] : 0, minute: parts.count > 4 ? parts[4] : 0
        )))
    }

    private func listen(
        _ start: Date, _ title: String = "Song", artist: String = "Artist", album: String? = nil, length: TimeInterval = 200, id: String? = nil
    ) -> Listen {
        Listen(title: title, artist: artist, album: album, trackID: id, startedAt: start, duration: length)
    }

    // MARK: Periods

    @Test func emptyInputGivesZeros() throws {
        let calendar = try calendar()
        for range in StatsRange.allCases {
            let stats = ListeningStats([], range: range, calendar: calendar, now: try date("2026-03-18 12:00", calendar))
            #expect(stats.total == .init() && stats.previous == .init())
            #expect(stats.change == nil && stats.bestDay == nil && stats.busiestHour == nil)
            #expect(stats.longestStreak.days == 0 && stats.currentStreak.days == 0)
            #expect(stats.top.values.allSatisfy { $0.isEmpty })
        }
    }

    @Test(arguments: [
        (StatsRange.today, "2026-03-18 00:00", 24), (.week, "2026-03-16 00:00", 7), (.month, "2026-03-01 00:00", 31), (.year, "2026-01-01 00:00", 12),
    ])
    func periodStartsAtTheFirstSecond(range: StatsRange, start: String, bars: Int) throws {
        let calendar = try calendar()
        let start = try date(start, calendar)
        let now = try date("2026-03-18 12:00", calendar)
        let stats = ListeningStats(
            [listen(now.addingTimeInterval(60)), listen(now), listen(start), listen(start.addingTimeInterval(-1))],
            range: range, calendar: calendar, now: now
        )
        #expect(stats.total.plays == 2)
        #expect(stats.timeline.count == bars)
        #expect(stats.timeline.first?.start == start && stats.timeline.first?.totals.plays == 1)
        #expect(stats.timeline.reduce(0) { $0 + $1.totals.plays } == 2)
    }

    @Test func weekStartsWhereTheCalendarSays() throws {
        for (firstWeekday, start) in [(1, "2026-03-15"), (2, "2026-03-16"), (7, "2026-03-14")] {
            let calendar = try calendar(firstWeekday: firstWeekday)
            let stats = ListeningStats([], range: .week, calendar: calendar, now: try date("2026-03-18 12:00", calendar))
            let expected = try date(start, calendar)
            #expect(stats.timeline.first?.start == expected)
        }
    }

    // MARK: Period before

    @Test func changeComparesTheSamePartOfThePeriodBefore() throws {
        let calendar = try calendar()
        let now = try date("2026-03-10 12:00", calendar)
        let listens = try ["2026-03-10 11:00", "2026-03-05 10:00", "2026-03-01 10:00", "2026-02-20 10:00", "2026-02-10 12:00", "2026-02-01 00:00", "2026-01-31 23:59"]
            .map { listen(try date($0, calendar)) }
        let stats = ListeningStats(listens, range: .month, calendar: calendar, now: now)
        #expect(stats.previous.plays == 2)
        #expect(stats.change == 0.5 && stats.comparesTime)
        #expect(stats.changeText?.hasSuffix("more than by this time last month") == true)
    }

    @Test func endOfALongMonthIsComparedWithTheWholeShortOne() throws {
        let calendar = try calendar()
        let listens = [listen(try date("2026-03-01 00:00", calendar)), listen(try date("2026-02-28 11:00", calendar))]
        let stats = ListeningStats(listens, range: .month, calendar: calendar, now: try date("2026-03-31 12:00", calendar))
        #expect(stats.previous.plays == 1 && stats.total.plays == 1)
    }

    @Test func changeCountsPlaysWhenALengthIsMissing() throws {
        let calendar = try calendar()
        let now = try date("2026-03-18 12:00", calendar)
        let yesterday = try date("2026-03-17 09:00", calendar)
        let stats = ListeningStats(
            [listen(now, length: 1_000), listen(yesterday, length: 0), listen(yesterday)], range: .today, calendar: calendar, now: now
        )
        #expect(!stats.comparesTime && stats.change == -0.5)
        #expect(stats.changeText?.hasSuffix("fewer plays than by this time yesterday") == true)
    }

    // MARK: Daylight saving

    @Test(arguments: [("2026-03-29", 23), ("2026-10-25", 25)])
    func daysWhenClocksChangeKeepTheirHours(day: String, length: Int) throws {
        let calendar = try calendar()
        let start = try date(day, calendar)
        let last = try date("\(day) 23:30", calendar)
        let listens = [listen(last), listen(start.addingTimeInterval(2 * 3_600)), listen(start)]
        let stats = ListeningStats(listens, range: .today, calendar: calendar, now: last)
        #expect(stats.timeline.count == length)
        #expect(stats.timeline.last?.totals.plays == 1 && stats.timeline[2].totals.plays == 1)
        #expect(stats.hours[0] == 1 && stats.hours[length == 23 ? 3 : 2] == 1 && stats.hours[23] == 1)
        let month = ListeningStats(listens, range: .month, calendar: calendar, now: last)
        #expect(month.activeDays == 1 && month.bestDay?.start == start)
    }

    @Test func daysAreRightWhereMidnightIsSkipped() throws {
        let calendar = try calendar("America/Sao_Paulo")
        let listens = try (1...6).reversed().map { listen(try date("2018-11-0\($0) 01:30", calendar)) }
        let stats = ListeningStats(listens, range: .month, calendar: calendar, now: try date("2018-11-06 12:00", calendar))
        #expect(stats.timeline.count == 30)
        #expect(stats.timeline.prefix(7).map(\.totals.plays) == [1, 1, 1, 1, 1, 1, 0])
        #expect(stats.timeline.allSatisfy { calendar.startOfDay(for: $0.start) == $0.start })
        #expect(stats.currentStreak.days == 6 && stats.longestStreak.days == 6)
    }

    // MARK: Streaks

    @Test func aStreakLastsUntilADayIsOver() throws {
        let calendar = try calendar()
        let listens = try ["2026-03-17 23:59", "2026-03-16 00:00", "2026-03-15 12:00", "2026-03-10 12:00"].map { listen(try date($0, calendar)) }
        func streak(at now: String) throws -> Int {
            ListeningStats(listens, range: .month, calendar: calendar, now: try date(now, calendar)).currentStreak.days
        }
        #expect(try streak(at: "2026-03-17 23:59") == 3)
        #expect(try streak(at: "2026-03-18 23:59") == 3)
        #expect(try streak(at: "2026-03-19 00:00") == 0)
    }

    @Test func longestStreakReachesPastThePeriodOnlyIfItTouchesIt() throws {
        let calendar = try calendar()
        let days = ["2026-03-12", "2026-03-11", "2026-03-02", "2026-03-01", "2026-02-28", "2026-02-10", "2026-02-09", "2026-02-08", "2026-02-07"]
        let stats = ListeningStats(
            try days.map { listen(try date($0, calendar)) }, range: .month, calendar: calendar, now: try date("2026-03-20", calendar)
        )
        #expect(stats.longestStreak == .init(days: 3))
        #expect(stats.currentStreak == .init())
        #expect(stats.activeDays == 4)
    }

    @Test func aStreakUpToTheFirstKnownDayMayBeLonger() throws {
        let calendar = try calendar()
        let now = try date("2026-03-03 12:00", calendar)
        let listens = (0..<60).compactMap { calendar.date(byAdding: .day, value: -$0, to: now) }.map { listen($0) }
        #expect(ListeningStats(listens.filter { $0.startedAt >= StatsRange.today.historyStart(now: now, calendar: calendar) },
                               range: .today, calendar: calendar, now: now).currentStreak == .init(days: 31, isCut: true))
        let since = StatsRange.year.historyStart(now: now, calendar: calendar)
        #expect(ListeningStats(listens, range: .today, calendar: calendar, now: now, since: since).currentStreak == .init(days: 60))
    }

    @Test func onlyStreaksThatUnknownDaysCouldChangeAreCut() throws {
        let calendar = try calendar()
        let listens = try ["2026-03-20", "2026-03-10", "2026-03-09", "2026-03-08"].map { listen(try date($0, calendar)) }
        let stats = ListeningStats(
            listens, range: .month, calendar: calendar, now: try date("2026-03-20 12:00", calendar), since: try date("2026-03-07 15:00", calendar)
        )
        #expect(stats.currentStreak == .init(days: 1))
        #expect(stats.longestStreak == .init(days: 3, isCut: true))
    }

    // MARK: Lengths

    @Test func missingLengthsAreCountedAndNotInvented() throws {
        let calendar = try calendar()
        let now = try date("2026-03-18 12:00", calendar)
        let some = ListeningStats([listen(now), listen(now, length: 0), listen(now, length: 100)], range: .week, calendar: calendar, now: now)
        #expect(some.total == .init(plays: 3, time: 300, playsWithoutLength: 1) && some.total.hasTime)
        let none = ListeningStats([listen(now, length: 0)], range: .week, calendar: calendar, now: now)
        #expect(!none.total.hasTime && none.total.plays == 1)
    }

    // MARK: Groups

    @Test func spellingsOfOneSongAreOneSong() throws {
        let calendar = try calendar()
        let now = try date("2026-03-18 12:00", calendar)
        let cover = URL(string: "https://example.com/a.jpg")
        var older = listen(now.addingTimeInterval(-60), " paper LANTERNS ", artist: "mira vale", album: "Slow Harbour", id: "abc")
        older.artworkURL = cover
        let stats = ListeningStats([
            listen(now, "Paper Lanterns", artist: "Mira Vale", album: " "),
            older,
            listen(now, "Paper Lanterns", artist: "Someone Else", length: 0),
        ], range: .month, calendar: calendar, now: now)
        #expect(stats.songCount == 2 && stats.artistCount == 2)
        let first = try #require(stats.top[.songs]?.first)
        #expect(first.title == "Paper Lanterns" && first.subtitle == "Mira Vale" && first.plays == 2)
        #expect(first.artworkURL == cover && first.track?.id == "abc" && first.track?.duration == 200)
        #expect(stats.top[.songs]?.last?.track == nil)
        #expect(stats.top[.artists]?.map(\.title) == ["Mira Vale", "Someone Else"])
        #expect(stats.top[.albums]?.map(\.title) == ["Slow Harbour"])
    }

    @Test func topListsAreRankedAndEndAtTen() throws {
        let calendar = try calendar()
        let now = try date("2026-03-18 12:00", calendar)
        let listens = (1...12).flatMap { number in (0..<number).map { listen(now.addingTimeInterval(Double(-$0)), "Song \(number)") } }
        let stats = ListeningStats(listens, range: .today, calendar: calendar, now: now)
        #expect(stats.top[.songs]?.map(\.plays) == Array((3...12).reversed()))
        #expect(stats.songCount == 12)
        #expect(stats.busiestHour == 11)
    }

    // MARK: Speed

    @Test func everyDayOfThePeriodIsThere() throws {
        let calendar = try calendar()
        let now = try date("2026-03-18 12:00", calendar)
        let listens = [listen(try date("2026-03-18 08:00", calendar)), listen(try date("2026-03-01 23:30", calendar)), listen(try date("2026-01-02 14:00", calendar))]
        func days(_ range: StatsRange) -> [ListeningStats.Bar] { ListeningStats(listens, range: range, calendar: calendar, now: now).days }
        #expect(days(.today).isEmpty)
        #expect(days(.week).count == 7 && days(.month).count == 31)
        let year = days(.year)
        #expect(year.count == 365)
        #expect(year.indices.filter { year[$0].totals.plays == 1 } == [1, 59, 76])
    }

    @Test func partsOfTheDayAddUp() throws {
        let calendar = try calendar()
        let listens = try ["04:59", "05:00", "16:00", "21:30"].map { listen(try date("2026-03-18 \($0)", calendar)) }
        let stats = ListeningStats(listens, range: .today, calendar: calendar, now: try date("2026-03-18 23:00", calendar))
        #expect(stats.dayParts == [.night: 0.25, .morning: 0.25, .afternoon: 0.25, .evening: 0.25])
    }

    @Test func aYearOfHeavyListeningIsQuick() throws {
        let calendar = try calendar()
        let now = try date("2026-12-31 23:00", calendar)
        let listens = (0..<50_000).map {
            listen(now.addingTimeInterval(Double(-$0) * 630), "Song \($0 % 9_000)", artist: "Artist \($0 % 700)", album: "Album \($0 % 2_000)")
        }
        var stats: ListeningStats?
        let time = ContinuousClock().measure { stats = ListeningStats(listens, range: .year, calendar: calendar, now: now) }
        #expect(stats?.total.plays == 50_000 - (stats?.previous.plays ?? 0))
        #expect(time < .seconds(2), "\(time)")
        print("50,000 plays: \(time)")
    }
}

@MainActor
struct StatsModelTests {
    @Observable
    final class FakeListens: ListenHistoryProviding {
        let localRevision = 0
        var answer: Result<ListenHistory, any Error> = .success(ListenHistory(listens: []))
        var starts: [Date] = []

        func add(_ listen: Listen) {}
        func clearLocal() {}
        func history(from source: StatsSource, since start: Date, refresh: Bool) async throws -> ListenHistory {
            starts.append(start)
            return try answer.get()
        }
    }

    private func key(_ range: StatsRange) -> StatsModel.Key { .init(source: .local, range: range) }

    @Test func oneLoadServesEveryRangeItCovers() async {
        let (model, listens) = (StatsModel(), FakeListens())
        await model.load(key(.month), from: listens)
        #expect(Set(model.snapshots.keys) == [key(.today), key(.week), key(.month)])
        await model.load(key(.year), from: listens)
        #expect(model.snapshots.count == 4)
        #expect(listens.starts.count == 2 && listens.starts[1] < listens.starts[0])
    }

    @Test func aCutHistoryIsOnlyUsedForItsOwnRange() async {
        let (model, listens) = (StatsModel(), FakeListens())
        listens.answer = .success(ListenHistory(listens: [], isComplete: false))
        await model.load(key(.year), from: listens)
        #expect(Set(model.snapshots.keys) == [key(.year)])
    }

    @Test func aFailureKeepsTheNumbersOnScreen() async {
        let (model, listens) = (StatsModel(), FakeListens())
        await model.load(key(.month), from: listens)
        listens.answer = .failure(LastWaveError.invalidInput("No answer"))
        await model.load(key(.month), from: listens, refresh: true)
        #expect(model.snapshots[key(.month)] != nil && model.failures[key(.month)] != nil)
        listens.answer = .success(ListenHistory(listens: []))
        await model.load(key(.month), from: listens)
        #expect(model.failures.isEmpty)
    }
}
