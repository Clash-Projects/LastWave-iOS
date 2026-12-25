import Foundation
import Observation

/// Sends songs heard here to the history of the signed-in YouTube Music account, wherever their sound came from, and
/// brings in what the account played elsewhere. A play that can't be sent is dropped: YouTube takes no date with it.
@MainActor
@Observable
final class HistorySync: HistorySyncing {
    private struct Memory: Codable {
        var isOn = true
        /// Plays from before this stay away.
        var clearedAt: Date?
        /// The latest songs at that time. YouTube only names their day.
        var cleared: Set<Track.ID> = []
    }

    private static let key = "youTubeHistory"

    private var memory: Memory
    private(set) var isRunning = false
    private(set) var lastSync: Date?
    private(set) var problem: String?

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let library: any LibraryStoring
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let retryDelay: Duration
    /// The last play on its way; each one waits for the one before.
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var pulling: Task<Void, Never>?

    init(accounts: AccountStore, library: any LibraryStoring, preferences: UserDefaults = .standard, retryDelay: Duration = .seconds(2)) {
        self.accounts = accounts
        self.library = library
        self.preferences = preferences
        self.retryDelay = retryDelay
        memory = preferences.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
    }

    var isOn: Bool { memory.isOn }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        memory.isOn = on
        save()
        problem = nil
        if on { syncNow() } else { pulling?.cancel() }
    }

    func refresh() {
        if lastSync.map({ $0.timeIntervalSinceNow < -LibrarySync.pause }) ?? true { syncNow() }
    }

    /// For tests: returns when nothing runs any more.
    func finish() async {
        await sending?.value
        await pulling?.value
    }

    private func save() { preferences.set(try? JSONEncoder().encode(memory), forKey: Self.key) }

    /// Nil when nothing may be sent or fetched.
    private var youTube: YouTubeLibrary? { isOn && accounts.account(for: .youTube)?.isExpired == false ? accounts.youTube : nil }

    /// One account's plays must never reach another.
    private func isCurrent(_ library: YouTubeLibrary) -> Bool { !Task.isCancelled && youTube?.session == library.session }

    // MARK: To YouTube Music

    func report(_ listen: Listen) {
        guard let id = listen.trackID, id.count == 11, let youTube else { return }
        sending = Task { [sending] in
            await sending?.value
            try? await send(id, to: youTube)
        }
    }

    private func send(_ id: Track.ID, to youTube: YouTubeLibrary) async throws {
        guard isCurrent(youTube) else { return }
        let address = try await accounts.noticingExpiry(.youTube) { try await youTube.playAddress(of: id) }
        for attempt in 1...3 {
            guard isCurrent(youTube) else { return }
            // A lost connection ends it: the play may have arrived, and must not count twice.
            let status = try await youTube.tube.visit(address, session: youTube.session).status
            guard status == 408 || status == 429 || status >= 500 else { return }
            try await Task.sleep(for: retryDelay * attempt)
        }
    }

    // MARK: From YouTube Music

    func syncNow() {
        guard !isRunning, let youTube else { return }
        isRunning = true
        pulling = Task {
            // What was just heard here should be there first.
            await sending?.value
            do {
                let groups = try await accounts.noticingExpiry(.youTube) { try await youTube.catalog.history() }
                if isCurrent(youTube) {
                    let new = Self.plays(
                        in: groups, missingFrom: library.history, clearedAt: memory.clearedAt, cleared: memory.cleared, now: .now, calendar: .current
                    )
                    if !new.isEmpty { library.merge(LibraryBackup(history: new)) }
                    lastSync = .now
                    problem = nil
                }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            isRunning = false
        }
    }

    func clear() {
        if accounts.account(for: .youTube) != nil {
            let recent = Date.now.addingTimeInterval(-2 * 86_400)
            if memory.clearedAt.map({ $0 < recent }) ?? true { memory.cleared = [] }
            memory.cleared.formUnion(library.history.filter { $0.playedAt > recent }.map(\.track.id))
            memory.clearedAt = .now
            save()
        }
        library.clearHistory()
    }

    /// YouTube says "Today" or "November 2026", never a time. A song counts as known when it is already here for that
    /// time, and new ones are placed between their neighbours.
    static func plays(
        in groups: [HistoryGroup], missingFrom here: [HistoryEntry], clearedAt: Date?, cleared: Set<Track.ID>, now: Date, calendar: Calendar
    ) -> [HistoryEntry] {
        let known = Dictionary(grouping: here, by: \.track.id)
        // YouTube's day may start at another hour than this device's.
        let slack: TimeInterval = 6 * 3_600
        var time = now
        var new: [HistoryEntry] = []
        for group in groups {
            guard let (span, isDay) = period(group.title, now: now, calendar: calendar) else { continue }
            if let clearedAt, span.upperBound <= clearedAt || (!isDay && span.lowerBound < clearedAt) { continue }
            for track in group.tracks where track.podcast == nil {
                // Songs of longer periods were placed at their end, so a later date fits them too.
                let played = known[track.id]?.map(\.playedAt)
                    .filter { $0 >= span.lowerBound - slack && (!isDay || $0 < span.upperBound + slack) }.max()
                if let played {
                    time = min(time, played)
                    continue
                }
                if let clearedAt, span.lowerBound < clearedAt, cleared.contains(track.id) { continue }
                time = max(min(time, span.upperBound).addingTimeInterval(-1), span.lowerBound)
                new.append(HistoryEntry(id: UUID(), track: track, playedAt: time))
            }
        }
        return new
    }

    static func period(_ title: String, now: Date, calendar: Calendar) -> (span: Range<Date>, isDay: Bool)? {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        switch title.lowercased() {
        case "today": return (today..<day(1), true)
        case "yesterday": return (day(-1)..<today, true)
        case "this week": return (day(-7)..<day(-1), false)
        case "last week":
            let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
            return (day(-14)..<min(week, day(-1)), false)
        case let title:
            let words = title.split(separator: " ")
            var english = Calendar(identifier: .gregorian)
            english.locale = Locale(identifier: "en_US")
            english.timeZone = calendar.timeZone
            guard let name = words.first, let index = english.monthSymbols.firstIndex(where: { $0.lowercased() == name }) else { return nil }
            let current = english.dateComponents([.year, .month], from: now)
            guard let thisYear = current.year, let thisMonth = current.month else { return nil }
            let year = words.count > 1 ? Int(words[1]) : index + 1 <= thisMonth ? thisYear : thisYear - 1
            guard let year, let start = english.date(from: DateComponents(year: year, month: index + 1)),
                  let end = english.date(byAdding: .month, value: 1, to: start), start < min(end, day(-1)) else { return nil }
            return (start..<min(end, day(-1)), false)
        }
    }
}
