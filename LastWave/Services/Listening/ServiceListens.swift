import Foundation

/// The history kept by Last.fm and ListenBrainz, with a copy on disk so that only new plays are fetched.
actor ServiceListens {
    private struct Saved: Codable {
        var username: String
        /// Newest first.
        var listens: [Listen]
        /// Nothing is missing after this moment.
        var completeSince: Date
        var fetchedAt: Date
    }

    private struct Fetched {
        var listens: [Listen] = []
        var isComplete = false
        var failure: (any Error)?
    }

    /// One call stops here; the next one goes on further back.
    private static let limit = 10_000
    /// An answer this recent is used again.
    private static let freshness: TimeInterval = 300
    private static let day: TimeInterval = 86_400

    private let folder: URL
    private let fetch: ServiceFetch
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var saved: [ScrobbleService: Saved] = [:]
    private var running: [ScrobbleService: Task<ListenHistory, any Error>] = [:]
    /// Goes up when a service is forgotten, so an answer still on its way is not saved.
    private var generation: [ScrobbleService: Int] = [:]

    init(folder: URL, fetch: @escaping ServiceFetch, sleep: @escaping @Sendable (TimeInterval) async throws -> Void) {
        self.folder = folder
        self.fetch = fetch
        self.sleep = sleep
    }

    func forget(_ service: ScrobbleService) {
        generation[service, default: 0] += 1
        saved[service] = nil
        try? FileManager.default.removeItem(at: url(of: service))
    }

    /// One request per service at a time: the second one finds the answer of the first.
    func history(login: ScrobbleLogin, since start: Date, refresh: Bool) async throws -> ListenHistory {
        let service = login.account.service
        let task = Task { [earlier = running[service], started = generation[service, default: 0]] in
            _ = await earlier?.result
            return try await self.read(login, since: start, refresh: refresh, started: started)
        }
        running[service] = task
        return try await task.valueUnlessCancelled()
    }

    private func read(_ login: ScrobbleLogin, since start: Date, refresh: Bool, started: Int) async throws -> ListenHistory {
        let service = login.account.service
        let old = load(service).flatMap { $0.username == login.account.username ? $0 : nil }
        func answer(_ saved: Saved, at savedAt: Date? = nil) -> ListenHistory {
            ListenHistory(
                listens: saved.listens.filter { $0.startedAt >= start }, isComplete: saved.completeSince <= start, savedAt: savedAt
            )
        }
        if let old, !refresh, old.completeSince <= start, -old.fetchedAt.timeIntervalSinceNow < Self.freshness { return answer(old) }

        let now = Date.now
        var new: Saved
        do {
            // Phones that were offline send plays late, Last.fm takes them for up to 14 days.
            let from = old.map { max($0.fetchedAt.addingTimeInterval(-Self.day * (refresh ? 14 : 1)), $0.completeSince) } ?? start
            let recent = await pages(login, from: from, to: nil)
            if let failure = recent.failure, old != nil || recent.listens.isEmpty { throw failure }
            new = Saved(
                username: login.account.username, listens: recent.listens,
                completeSince: recent.isComplete ? from : recent.listens.last?.startedAt ?? now, fetchedAt: now
            )
            if let old, recent.isComplete {
                new.listens += old.listens.filter { $0.startedAt < from }
                new.completeSince = old.completeSince
            }
        } catch {
            if let old { return answer(old, at: old.fetchedAt) }
            throw error
        }

        if old != nil, new.completeSince > start {
            let older = await pages(login, from: start, to: new.completeSince)
            let known = Set(new.listens.filter { $0.startedAt <= new.completeSince }.map(Self.key))
            new.listens += older.listens.filter { $0.startedAt <= new.completeSince && !known.contains(Self.key($0)) }
            new.completeSince = older.isComplete ? start : older.listens.last?.startedAt ?? new.completeSince
        }
        if generation[service, default: 0] == started { save(new, for: service) }
        return answer(new)
    }

    /// What could be read before an error counts too.
    private func pages(_ login: ScrobbleLogin, from start: Date, to end: Date?) async -> Fetched {
        var fetched = Fetched()
        var seen: Set<String> = []
        // Last.fm counts pages, ListenBrainz wants the time to continue from.
        var cursor: Int? = login.account.service == .lastFM ? 1 : end.map { Int($0.timeIntervalSince1970) + 1 } ?? 0
        while let position = cursor {
            if fetched.listens.count >= Self.limit { return fetched }
            do {
                let page = try await self.page(login, at: position, from: start, to: end)
                fetched.listens += page.listens.filter { $0.startedAt >= start && seen.insert(Self.key($0)).inserted }
                let isPastStart = page.listens.last.map { $0.startedAt < start } ?? true
                cursor = isPastStart ? nil : page.next
            } catch {
                fetched.failure = error
                return fetched
            }
        }
        fetched.isComplete = true
        return fetched
    }

    private func page(_ login: ScrobbleLogin, at position: Int, from start: Date, to end: Date?) async throws -> ListenPage {
        var attempt = 1
        while true {
            do {
                return switch login.account.service {
                case .lastFM: try await LastFM.listens(page: position, from: start, to: end, login: login, fetch: fetch)
                case .listenBrainz: try await ListenBrainz.listens(before: position, login: login, fetch: fetch)
                }
            } catch {
                var wait: TimeInterval = 0
                switch (error as? ScrobbleFailure)?.kind {
                case .later(let asked): wait = asked
                case .login, .refused: throw error
                case nil: break
                }
                // Someone is looking at a spinner.
                if attempt == 3 || wait > 10 { throw error }
                try await sleep(max(wait, Double(attempt)))
                attempt += 1
            }
        }
    }

    private static func key(_ listen: Listen) -> String {
        "\(Int(listen.startedAt.timeIntervalSince1970))|\(listen.title)|\(listen.artist)"
    }

    // MARK: Disk

    private func url(of service: ScrobbleService) -> URL { folder.appending(path: "\(service.rawValue).json") }

    private func load(_ service: ScrobbleService) -> Saved? {
        if saved[service] == nil {
            saved[service] = (try? Data(contentsOf: url(of: service))).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        }
        return saved[service]
    }

    private func save(_ new: Saved, for service: ScrobbleService) {
        saved[service] = new
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(new).write(to: url(of: service), options: .atomic)
    }
}
