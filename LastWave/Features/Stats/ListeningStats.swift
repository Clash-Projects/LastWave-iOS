import Foundation

enum StatsRange: CaseIterable, Hashable, Sendable {
    case today, week, month, year

    var unit: Calendar.Component {
        switch self {
        case .today: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// What one bar of the timeline covers.
    var barUnit: Calendar.Component {
        switch self {
        case .today: .hour
        case .week, .month: .day
        case .year: .month
        }
    }

    func period(at date: Date, calendar: Calendar) -> DateInterval {
        calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
    }

    /// The same moment one period earlier, so that half a month is compared with half a month.
    func previousMoment(before now: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: unit, value: -1, to: now) ?? now
    }

    /// Plays are needed from here on. Short ranges share one start: they switch at once, and streaks can reach past the period.
    func historyStart(now: Date, calendar: Calendar) -> Date {
        let range = self == .year ? StatsRange.year : .month
        return range.period(at: range.previousMoment(before: now, calendar: calendar), calendar: calendar).start
    }
}

/// Everything the Stats screen shows for one period.
struct ListeningStats: Sendable {
    struct Totals: Equatable, Sendable {
        var plays = 0
        /// Only of plays whose length is known.
        var time: TimeInterval = 0
        var playsWithoutLength = 0

        var hasTime: Bool { time > 0 }

        mutating func add(_ listen: Listen) {
            plays += 1
            if let heard = listen.heardSeconds {
                // Unique seconds actually heard, never more than the song.
                time += listen.duration > 0 ? min(heard, listen.duration) : heard
            } else if listen.duration > 0 { time += listen.duration } else { playsWithoutLength += 1 }
        }
    }

    struct Bar: Equatable, Identifiable, Sendable {
        var start: Date
        var totals = Totals()
        var id: Date { start }
    }

    struct Streak: Equatable, Sendable {
        var days = 0
        /// It may be longer: it goes back to the first day there is data for, or part of the period is not known.
        var isCut = false
    }

    /// When in the day somebody listens.
    enum DayPart: CaseIterable, Hashable, Sendable {
        case morning, afternoon, evening, night

        init(hour: Int) {
            self = switch hour {
            case 5..<12: .morning
            case 12..<17: .afternoon
            case 17..<22: .evening
            default: .night
            }
        }
    }

    enum TopKind: CaseIterable, Hashable, Sendable { case songs, artists, albums }

    struct TopItem: Identifiable, Sendable {
        struct ID: Hashable, Sendable { var name: String, artist: String }

        var id: ID
        var title: String
        var subtitle: String?
        var artworkURL: URL?
        var plays: Int
        /// Songs played in this app can be played again.
        var track: Track?
    }

    let range: StatsRange
    private(set) var total = Totals()
    /// The period before, up to the same moment.
    private(set) var previous = Totals()
    private(set) var songCount = 0
    private(set) var artistCount = 0
    private(set) var activeDays = 0
    /// Covers the whole period, days to come included.
    private(set) var timeline: [Bar]
    /// Every day of the period, days to come included; empty for a single day.
    private(set) var days: [Bar] = []
    /// Plays by hour of the day, 24 entries.
    private(set) var hours = Array(repeating: 0, count: 24)
    /// Plays by weekday (Monday first, 7 rows) and hour of the day (24 columns), this period only.
    private(set) var weekdayHours = Array(repeating: Array(repeating: 0, count: 24), count: 7)
    private(set) var bestDay: Bar?
    /// The longest one that touches the period.
    private(set) var longestStreak = Streak()
    private(set) var currentStreak = Streak()
    private(set) var top: [TopKind: [TopItem]] = [:]

    var busiestHour: Int? { total.plays > 0 ? hours.indices.max { hours[$0] < hours[$1] } : nil }

    /// Share of all plays in each part of the day.
    var dayParts: [DayPart: Double] {
        var parts: [DayPart: Double] = [:]
        for (hour, plays) in hours.enumerated() where plays > 0 { parts[DayPart(hour: hour), default: 0] += Double(plays) / Double(total.plays) }
        return parts
    }

    /// Time is compared only when no length is missing on either side.
    var comparesTime: Bool { total.playsWithoutLength == 0 && previous.playsWithoutLength == 0 }

    /// 0.25 for a quarter more than in the period before; nil when that one is empty.
    var change: Double? {
        let (new, old) = comparesTime ? (total.time, previous.time) : (Double(total.plays), Double(previous.plays))
        return old > 0 ? new / old - 1 : nil
    }

    /// `since` is where `listens` starts, which can be earlier than this range needs.
    init(_ listens: [Listen], range: StatsRange, calendar: Calendar, now: Date, since: Date? = nil) {
        self.range = range
        let period = range.period(at: now, calendar: calendar)
        let previousEnd = range.previousMoment(before: now, calendar: calendar)
        let previousStart = range.period(at: previousEnd, calendar: calendar).start
        timeline = Self.emptyBars(of: range.barUnit, period: period, calendar: calendar)

        // Asking the calendar for every play is slow, and neighbours are mostly of the same day.
        var day = DateInterval(start: now, duration: 0)
        var dayBar = 0
        var days: [Date: Totals] = [:]
        var tallies: [RawSong: Tally] = [:]
        for listen in listens where listen.startedAt <= now {
            let time = listen.startedAt
            if time < day.start || time >= day.end {
                day = calendar.dateInterval(of: .day, for: time) ?? DateInterval(start: calendar.startOfDay(for: time), duration: 86_400)
                dayBar = timeline.lastIndex { $0.start <= day.start } ?? 0
            }
            days[day.start, default: Totals()].add(listen)
            if time >= period.start {
                let sinceMidnight = Int(time.timeIntervalSince(day.start)) / 3_600
                total.add(listen)
                timeline[range == .today ? min(sinceMidnight, timeline.count - 1) : dayBar].totals.add(listen)
                let hour = day.duration == 86_400 ? sinceMidnight : calendar.component(.hour, from: time)
                hours[hour] += 1
                // Calendar weekdays run Sunday=1...Saturday=7; rows here run Monday first.
                weekdayHours[(calendar.component(.weekday, from: day.start) + 5) % 7][min(max(hour, 0), 23)] += 1
                tallies[RawSong(listen), default: Tally(listen)].add(listen)
            } else if time >= previousStart, time <= previousEnd {
                previous.add(listen)
            }
        }

        if range != .today {
            self.days = Self.emptyBars(of: .day, period: period, calendar: calendar).map { Bar(start: $0.start, totals: days[$0.start] ?? Totals()) }
        }
        let active = days.filter { $0.key >= period.start }
        activeDays = active.count
        bestDay = active.max { ($0.value.plays, $0.key) < ($1.value.plays, $1.key) }.map { Bar(start: $0.key, totals: $0.value) }
        findStreaks(
            in: days.keys.sorted(by: >), periodStart: period.start,
            dataStart: since ?? range.historyStart(now: now, calendar: calendar), calendar: calendar, now: now
        )
        for kind in TopKind.allCases {
            let groups = Self.groups(of: tallies.values, by: kind)
            switch kind {
            case .songs: songCount = groups.count
            case .artists: artistCount = groups.count
            case .albums: break
            }
            top[kind] = groups.sorted { $0.value.isAbove($1.value) }.prefix(10).map { TopItem(kind, id: $0.key, tally: $0.value) }
        }
    }

    private static func emptyBars(of unit: Calendar.Component, period: DateInterval, calendar: Calendar) -> [Bar] {
        var bars = [Bar(start: period.start)]
        while let date = calendar.date(byAdding: unit, value: bars.count, to: period.start), date < period.end {
            // Where clocks change at midnight a day starts at 1:00, and counting on from there would keep that hour.
            bars.append(Bar(start: unit == .hour ? date : calendar.startOfDay(for: date)))
        }
        return bars
    }

    /// `days` are the starts of all days with plays, newest first.
    private mutating func findStreaks(in days: [Date], periodStart: Date, dataStart: Date, calendar: Calendar, now: Date) {
        // Half a day before midnight is the day before, however long that day was.
        func dayBefore(_ day: Date) -> Date { calendar.startOfDay(for: day.addingTimeInterval(-43_200)) }

        var runs: [(newest: Date, oldest: Date, days: Int)] = []
        for day in days {
            if let last = runs.last, dayBefore(last.oldest) == day {
                runs[runs.count - 1] = (last.newest, day, last.days + 1)
            } else {
                runs.append((day, day, 1))
            }
        }
        let firstDay = calendar.startOfDay(for: dataStart)
        let streaks = runs.map { Streak(days: $0.days, isCut: $0.oldest <= firstDay) }
        // Today still has time to get its play.
        if let newest = runs.first?.newest, newest >= dayBefore(calendar.startOfDay(for: now)) { currentStreak = streaks[0] }
        longestStreak = zip(runs, streaks).filter { $0.0.newest >= periodStart }.map(\.1).max { $0.days < $1.days } ?? currentStreak
        if currentStreak.days > longestStreak.days { longestStreak = currentStreak }
        if firstDay > periodStart { longestStreak.isCut = true }
    }

    private static func groups(of tallies: some Sequence<Tally>, by kind: TopKind) -> [TopItem.ID: Tally] {
        var groups: [TopItem.ID: Tally] = [:]
        for tally in tallies {
            guard let id = TopItem.ID(kind, of: tally.newest) else { continue }
            if groups[id] == nil { groups[id] = tally } else { groups[id]?.merge(tally) }
        }
        return groups
    }
}

/// A song as the source spells it. Spellings are put together afterwards, so each is cleaned up only once.
private struct RawSong: Hashable {
    var title, artist: String
    var album: String?

    init(_ listen: Listen) { (title, artist, album) = (listen.title, listen.artist, listen.album) }
}

private struct Tally {
    var totals = ListeningStats.Totals()
    /// The latest play, with a cover and an ID from older ones when it has none.
    var newest: Listen

    init(_ listen: Listen) { newest = listen }

    mutating func add(_ listen: Listen) {
        totals.add(listen)
        keepNewest(listen)
    }

    mutating func merge(_ other: Tally) {
        totals.plays += other.totals.plays
        totals.time += other.totals.time
        totals.playsWithoutLength += other.totals.playsWithoutLength
        keepNewest(other.newest)
    }

    private mutating func keepNewest(_ listen: Listen) {
        var older = listen
        if listen.startedAt > newest.startedAt { swap(&older, &newest) }
        if newest.artworkURL == nil { newest.artworkURL = older.artworkURL }
        if newest.trackID == nil { newest.trackID = older.trackID }
    }

    /// Plays, then time, then the latest play, so that the order never changes by chance.
    func isAbove(_ other: Tally) -> Bool {
        (totals.plays, totals.time, newest.startedAt) > (other.totals.plays, other.totals.time, other.newest.startedAt)
    }
}

private extension ListeningStats.TopItem.ID {
    /// Nil when the play does not say, for example, its album.
    init?(_ kind: ListeningStats.TopKind, of listen: Listen) {
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let artist = clean(listen.artist)
        switch kind {
        case .songs: self.init(name: clean(listen.title), artist: artist)
        case .artists: self.init(name: artist, artist: "")
        case .albums: self.init(name: clean(listen.album ?? ""), artist: artist)
        }
        if name.isEmpty { return nil }
    }
}

private extension ListeningStats.TopItem {
    init(_ kind: ListeningStats.TopKind, id: ID, tally: Tally) {
        let listen = tally.newest
        self.init(id: id, title: listen.title, subtitle: listen.artist, artworkURL: listen.artworkURL, plays: tally.totals.plays)
        switch kind {
        case .songs: track = Track(listen)
        case .artists: (title, subtitle) = (listen.artist, nil)
        case .albums: title = listen.album ?? ""
        }
    }
}

private extension Track {
    init?(_ listen: Listen) {
        guard let id = listen.trackID else { return nil }
        self.init(
            id: id, title: listen.title, artists: [ArtistRef(name: listen.artist)], album: listen.album.map { AlbumRef(title: $0) },
            duration: listen.duration > 0 ? listen.duration : nil, artworkURL: listen.artworkURL
        )
    }
}
