import Foundation
import Observation
import OSLog

/// Everything played on this device, and what the connected services remember.
@MainActor
@Observable
final class ListenStore: ListenHistoryProviding {
    private(set) var localRevision = 0

    @ObservationIgnored private let log: ListenLog
    @ObservationIgnored private let scrobbler: Scrobbler
    /// The last write; each one waits for the one before, and readers wait for it.
    @ObservationIgnored private var writing: Task<Void, Never>?

    init(scrobbler: Scrobbler, folder: URL = .applicationSupportDirectory.appending(path: "Listens")) {
        self.scrobbler = scrobbler
        log = ListenLog(folder: folder)
    }

    func add(_ listen: Listen) {
        write { await $0.append(listen.cleaned) }
    }

    func clearLocal() {
        write { await $0.clear() }
    }

    func history(from source: StatsSource, since start: Date, refresh: Bool) async throws -> ListenHistory {
        switch source {
        case .local:
            await writing?.value
            return ListenHistory(listens: try await log.listens(since: start))
        case .service(let service):
            guard let login = scrobbler.login(for: service) else {
                throw LastWaveError.notFound("\(service.title) isn't connected.")
            }
            return try await scrobbler.serviceListens.history(login: login, since: start, refresh: refresh)
        }
    }

    private func write(_ change: @escaping @Sendable (ListenLog) async -> Void) {
        writing = Task { [log, writing] in
            await writing?.value
            await change(log)
        }
        localRevision += 1
    }
}

/// One file per month with one play per line: adding a play never rewrites older ones, and a short period reads little.
actor ListenLog {
    private static let log = Logger(subsystem: "in.clashprojects.lastwave", category: "listens")

    private let folder: URL
    /// Months read so far, oldest play first.
    private var months: [String: [Listen]] = [:]

    init(folder: URL) {
        self.folder = folder
    }

    func append(_ listen: Listen) {
        let name = Self.month(of: listen.startedAt)
        do {
            // Reading first also repairs a file whose last line was cut off.
            var listens = try month(name)
            let line = try JSONEncoder().encode(listen) + Data(",\n".utf8)
            let file = url(of: name)
            if !FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data().write(to: file)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            listens.append(listen)
            months[name] = listens
        } catch {
            // Read again next time, in case half a line was written.
            months[name] = nil
            Self.log.error("A play could not be saved: \(error)")
        }
    }

    func clear() {
        months = [:]
        try? FileManager.default.removeItem(at: folder)
    }

    /// Newest first.
    func listens(since start: Date) throws -> [Listen] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let first = Self.month(of: start)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".month") }.map { String($0.dropLast(6)) }.filter { $0 >= first }
        let all = try names.flatMap { try month($0) }.filter { $0.startedAt >= start }
        // A play may appear twice: once when it counted, once with final heard seconds. Last wins.
        var byID: [UUID: Listen] = [:]
        for listen in all { byID[listen.id] = listen }
        return byID.values.sorted { $0.startedAt > $1.startedAt }
    }

    private func month(_ name: String) throws -> [Listen] {
        if let known = months[name] { return known }
        let file = url(of: name)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let data = try Data(contentsOf: file)
        // The whole file as one list is several times faster than line by line. The null closes the last comma.
        let listens = (try? JSONDecoder().decode([Listen?].self, from: Data("[".utf8) + data + Data("null]".utf8)))?.compactMap(\.self)
        months[name] = try listens ?? repair(file, data)
        return months[name] ?? []
    }

    /// Keeps the damaged file under another name and goes on with every line that can still be read.
    private func repair(_ file: URL, _ data: Data) throws -> [Listen] {
        let lines = data.split(separator: UInt8(ascii: "\n")).map { $0.last == UInt8(ascii: ",") ? $0.dropLast() : $0 }
        let listens = lines.compactMap { try? JSONDecoder().decode(Listen.self, from: $0) }
        Self.log.error("A month of plays was damaged; \(listens.count) of \(lines.count) could be read")
        try FileManager.default.copyItem(at: file, to: file.appendingPathExtension("damaged-\(UUID().uuidString)"))
        let encoder = JSONEncoder()
        try listens.reduce(into: Data()) { $0 += try encoder.encode($1) + Data(",\n".utf8) }.write(to: file, options: .atomic)
        return listens
    }

    private func url(of month: String) -> URL { folder.appending(path: "\(month).month") }

    /// "2026-12", always by the same clock so a trip abroad cannot move a play to another file.
    private static func month(of date: Date) -> String {
        date.formatted(.iso8601.year().month())
    }
}
