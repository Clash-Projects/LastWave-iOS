import Foundation

/// One HTTP exchange; tests pass a fake.
typealias ServiceFetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum ServiceHTTP {
    static func live(idleTimeout: TimeInterval, totalTimeout: TimeInterval) -> ServiceFetch {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = idleTimeout
        configuration.timeoutIntervalForResource = totalTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                throw LastWaveError.badResponse("The server sent an unreadable answer.")
            }
            return (data, response)
        }
    }

    /// Throws `URLError.timedOut` when `work` takes longer than `limit`. `work` must stop when cancelled.
    static func withDeadline<Value: Sendable>(
        _ limit: Duration,
        _ work: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await withThrowingTaskGroup(of: Value.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw URLError(.timedOut)
            }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}

extension Task where Failure == any Error {
    /// Like `value`, but a cancelled caller stops waiting at once; the task itself runs on.
    func valueUnlessCancelled() async throws -> Success {
        let (results, continuation) = AsyncThrowingStream<Success, any Error>.makeStream()
        Task<Void, Never> {
            do {
                continuation.yield(try await value)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        for try await result in results { return result }
        // `Task` has an old member of the same name.
        throw _Concurrency.CancellationError()
    }
}

/// Shares one running request between everyone who asks for the same key, and keeps a success for `lifetime`.
actor SharedRequests<Value: Sendable> {
    private struct Entry {
        let task: Task<Value, any Error>
        var doneAt: ContinuousClock.Instant?
    }

    private let lifetime: Duration
    private var entries: [String: Entry] = [:]

    init(lifetime: Duration) {
        self.lifetime = lifetime
    }

    /// `fresh` ignores a kept answer.
    func value(
        for key: String,
        fresh: Bool = false,
        fetch: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let now = ContinuousClock.now
        let lifetime = lifetime
        entries = entries.filter { _, entry in
            guard let doneAt = entry.doneAt else { return true }
            return doneAt.duration(to: now) < lifetime
        }
        if let entry = entries[key], !(fresh && entry.doneAt != nil) {
            return try await entry.task.valueUnlessCancelled()
        }
        let task = Task<Value, any Error> {
            do {
                let value = try await fetch()
                entries[key]?.doneAt = .now
                return value
            } catch {
                entries[key] = nil
                throw error
            }
        }
        entries[key] = Entry(task: task)
        return try await task.valueUnlessCancelled()
    }
}
