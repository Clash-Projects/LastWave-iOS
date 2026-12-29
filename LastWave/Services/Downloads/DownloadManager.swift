import Foundation
import Network
import Observation

@MainActor
@Observable
final class DownloadManager: DownloadManaging {
    private(set) var items: [DownloadItem] = []

    /// What survives a relaunch.
    private struct Entry: Codable {
        var track: Track
        var quality: StreamQuality?
        var provider: String?
        var duration: TimeInterval?
        /// Set once the song is complete.
        var fileName: String?
        var bytes: Int64?
        var failure: String?
    }

    private struct Finished {
        var fileName: String
        var bytes: Int64
        var quality: StreamQuality
        var provider: String
        var duration: TimeInterval?
    }

    private static let maxRunning = 2
    private static let attempts = 3

    @ObservationIgnored private var finished: [Track.ID: Finished] = [:]
    @ObservationIgnored private var running: [Track.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var canvasTasks: [Track.ID: Task<Void, Never>] = [:]
    /// Songs downloaded before Canvas came with them get theirs once.
    @ObservationIgnored private var backfilledCanvas = false
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var isOnline = true
    @ObservationIgnored private var isCellular = false

    @ObservationIgnored private let resolver: any StreamResolving
    @ObservationIgnored private let canvases: (any CanvasProviding)?
    @ObservationIgnored private let writer: any HybridFileWriting
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let transfer: MediaTransfer
    @ObservationIgnored private let retryDelay: Duration

    init(
        resolver: any StreamResolving,
        writer: any HybridFileWriting,
        settings: AppSettings,
        canvases: (any CanvasProviding)? = nil,
        folder: URL = .applicationSupportDirectory.appending(path: "Downloads"),
        transfer: MediaTransfer = .live,
        retryDelay: Duration = .seconds(2),
        watchesNetwork: Bool = true
    ) {
        self.resolver = resolver
        self.writer = writer
        self.settings = settings
        self.canvases = canvases
        self.folder = folder
        self.transfer = transfer
        self.retryDelay = retryDelay
        prepareFolder()
        restore()
        watchCellularSetting()
        if watchesNetwork {
            Task { [weak self] in
                for await path in NWPathMonitor() {
                    guard let self else { return }
                    self.connectionChanged(isOnline: path.status == .satisfied, isCellular: path.usesInterfaceType(.cellular))
                }
            }
        }
        startNext()
    }

    var totalBytes: Int64 {
        items.reduce(0) { total, item in
            if case .done(let bytes) = item.state { total + bytes } else { total }
        }
    }

    func state(for trackID: Track.ID) -> DownloadItem.State? { items.first { $0.id == trackID }?.state }

    /// Adds songs to the queue; failed ones start over.
    func download(_ tracks: [Track]) {
        for track in tracks {
            switch state(for: track.id) {
            case nil: items.append(DownloadItem(track: track, state: .queued))
            case .failed: update(track.id) { $0.state = .queued }
            case .queued, .downloading: break
            case .done: fetchCanvas(for: track)
            }
        }
        save()
        startNext()
    }

    func remove(_ trackID: Track.ID) {
        running.removeValue(forKey: trackID)?.cancel()
        canvasTasks.removeValue(forKey: trackID)?.cancel()
        if let canvases { Task { await canvases.removeCanvas(for: trackID) } }
        if let file = finished.removeValue(forKey: trackID) { try? FileManager.default.removeItem(at: songURL(file.fileName)) }
        items.removeAll { $0.id == trackID }
        save()
        startNext()
    }

    func removeAll() {
        for task in running.values { task.cancel() }
        running = [:]
        for task in canvasTasks.values { task.cancel() }
        canvasTasks = [:]
        if let canvases {
            let ids = Array(finished.keys)
            Task { for id in ids { await canvases.removeCanvas(for: id) } }
        }
        for file in finished.values { try? FileManager.default.removeItem(at: songURL(file.fileName)) }
        finished = [:]
        items = []
        save()
    }

    func localStream(for trackID: Track.ID) -> AudioStream? {
        guard let file = finished[trackID] else { return nil }
        let url = songURL(file.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return AudioStream(source: .file(url), quality: file.quality, provider: file.provider, duration: file.duration)
    }

    func fileURL(for trackID: Track.ID) -> URL? {
        guard let file = finished[trackID] else { return nil }
        let url = songURL(file.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Oldest finished first (items are in download order); protected songs are never removed.
    func prune(toCapBytes cap: Int64, keeping: Set<Track.ID>) {
        guard cap > 0 else { return }
        var total = totalBytes
        for item in items where total > cap {
            guard case .done(let bytes) = item.state, !keeping.contains(item.id) else { continue }
            remove(item.id)
            total -= bytes
        }
    }

    // MARK: Queue

    /// Downloads wait, rather than fail, while there is no connection they may use.
    func connectionChanged(isOnline: Bool, isCellular: Bool) {
        self.isOnline = isOnline
        self.isCellular = isCellular
        if mayDownload { startNext(); backfillCanvas() } else { pauseAll() }
    }

    private var mayDownload: Bool { isOnline && (!isCellular || settings.downloadsOnCellular) }

    private func watchCellularSetting() {
        withObservationTracking { _ = settings.downloadsOnCellular } onChange: { [weak self] in
            // Runs before the new value is in place.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.connectionChanged(isOnline: self.isOnline, isCellular: self.isCellular)
                self.watchCellularSetting()
            }
        }
    }

    private func pauseAll() {
        for (id, task) in running {
            task.cancel()
            update(id) { $0.state = .queued }
        }
        running = [:]
    }

    private func startNext() {
        while mayDownload, running.count < Self.maxRunning,
              let track = items.first(where: { $0.state == .queued })?.track {
            update(track.id) { $0.state = .downloading(0) }
            running[track.id] = Task { await run(track) }
        }
    }

    private func run(_ track: Track) async {
        let partial = partialFolder.appending(path: "\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: partial) }
        do {
            let stream = try await fetch(track, to: partial)
            // Whoever cancelled this task has already taken care of the item.
            guard !Task.isCancelled else { return }
            try finish(track, stream: stream, file: partial)
        } catch {
            guard !Task.isCancelled else { return }
            update(track.id) { $0.state = .failed(error.localizedDescription) }
        }
        running[track.id] = nil
        save()
        startNext()
    }

    private func fetch(_ track: Track, to partial: URL) async throws -> AudioStream {
        var attempt = 1
        while true {
            do {
                let stream = try await resolver.stream(for: track, quality: settings.downloadQuality, fresh: attempt > 1)
                try Task.checkCancellation()
                update(track.id) {
                    $0.quality = stream.quality
                    $0.state = .downloading(0)
                }
                try await copy(stream.source, of: track.id, to: partial)
                guard MediaTransfer.fileExtension(of: partial) != nil else {
                    throw LastWaveError.badResponse("The server sent a file that can't be played.")
                }
                return stream
            } catch {
                try Task.checkCancellation()
                if attempt == Self.attempts || !Self.isWorthRetrying(error) { throw error }
                try await Task.sleep(for: retryDelay * attempt)
                attempt += 1
            }
        }
    }

    private static func isWorthRetrying(_ error: any Error) -> Bool {
        switch error as? LastWaveError {
        case .unplayable, .notFound, .invalidInput: false
        case .http, .badResponse, nil: true
        }
    }

    private func copy(_ source: StreamSource, of id: Track.ID, to partial: URL) async throws {
        let report: MediaTransfer.Progress = { [weak self] fraction in
            Task { @MainActor [weak self] in self?.progressed(id, to: fraction) }
        }
        switch source {
        case .file(let url):
            try? FileManager.default.removeItem(at: partial)
            try FileManager.default.copyItem(at: url, to: partial)
        case .remote(let url, let headers):
            try await transfer.run(url, headers, partial, settings.downloadsOnCellular, report)
            try await Self.repackage(partial)
        case .hybrid(let plan):
            try? FileManager.default.removeItem(at: partial)
            try await writer.write(plan, to: partial, progress: report)
        case .dash(let plan):
            try? FileManager.default.removeItem(at: partial)
            try await HybridFileWriter().write(plan, to: partial, progress: report)
        case .sabr(let plan):
            try? FileManager.default.removeItem(at: partial)
            try await HybridFileWriter().write(plan, to: partial, progress: report)
        case .hls:
            throw LastWaveError.unplayable("This song is only offered as a live stream, which can't be downloaded.")
        }
    }

    /// Opus arrives in a file iOS can't read.
    private nonisolated static func repackage(_ file: URL) async throws {
        guard let head = try FileHandle(forReadingFrom: file).read(upToCount: 4), OpusInMP4.isWebM(head) else { return }
        try Data(OpusInMP4.wrap([UInt8](Data(contentsOf: file)))).write(to: file, options: .atomic)
    }

    private func progressed(_ id: Track.ID, to fraction: Double) {
        // In steps of a percent, since every change redraws the rows that show it.
        guard case .downloading(let shown) = state(for: id), fraction >= shown + 0.01 else { return }
        update(id) { $0.state = .downloading(min(fraction, 1)) }
    }

    private func finish(_ track: Track, stream: AudioStream, file: URL) throws {
        guard let kind = MediaTransfer.fileExtension(of: file) else {
            throw LastWaveError.badResponse("The server sent a file that can't be played.")
        }
        let bytes = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        // Song ids differ by case alone, which some file systems ignore.
        let name = "\(UUID().uuidString).\(kind)"
        try FileManager.default.moveItem(at: file, to: songURL(name))
        finished[track.id] = Finished(
            fileName: name, bytes: bytes, quality: stream.quality, provider: stream.provider, duration: stream.duration
        )
        update(track.id) { $0.state = .done(bytes: bytes) }
        fetchCanvas(for: track)
    }

    /// The Canvas loop comes with the song, saved for offline play.
    /// Beside the download, never blocking or failing it.
    private func fetchCanvas(for track: Track) {
        guard let canvases, settings.showsCanvas, mayDownload, canvasTasks[track.id] == nil else { return }
        let allowsCellular = settings.downloadsOnCellular
        canvasTasks[track.id] = Task { [weak self] in
            await canvases.downloadCanvas(for: track, allowsCellular: allowsCellular)
            self?.canvasTasks[track.id] = nil
        }
    }

    private func backfillCanvas() {
        guard !backfilledCanvas else { return }
        backfilledCanvas = true
        for item in items where finished[item.id] != nil { fetchCanvas(for: item.track) }
    }

    private func update(_ id: Track.ID, _ change: (inout DownloadItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    // MARK: Disk

    private var songsFolder: URL { folder.appending(path: "Songs") }
    private var partialFolder: URL { folder.appending(path: "Partial") }
    private var indexURL: URL { folder.appending(path: "index.json") }
    private func songURL(_ name: String) -> URL { songsFolder.appending(path: name) }

    private func prepareFolder() {
        let files = FileManager.default
        try? files.removeItem(at: partialFolder)
        try? files.createDirectory(at: songsFolder, withIntermediateDirectories: true)
        try? files.createDirectory(at: partialFolder, withIntermediateDirectories: true)
        // Everything here can be downloaded again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try? folder.setResourceValues(values)
    }

    private func restore() {
        guard let data = try? Data(contentsOf: indexURL),
              let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return }
        for entry in entries {
            if let name = entry.fileName {
                guard let quality = entry.quality, let bytes = entry.bytes,
                      FileManager.default.fileExists(atPath: songURL(name).path)
                else { continue }
                finished[entry.track.id] = Finished(
                    fileName: name, bytes: bytes, quality: quality, provider: entry.provider ?? "", duration: entry.duration
                )
                items.append(DownloadItem(track: entry.track, state: .done(bytes: bytes), quality: quality))
            } else {
                items.append(DownloadItem(track: entry.track, state: entry.failure.map { .failed($0) } ?? .queued))
            }
        }
        // Songs that finished in the moment before the app was killed, and so are queued again.
        let known = Set(finished.values.map(\.fileName))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: songsFolder.path)) ?? [] where !known.contains(name) {
            try? FileManager.default.removeItem(at: songURL(name))
        }
    }

    /// Returns once the index on disk is up to date.
    func finishSaving() async { await saving?.value }

    private func save() {
        let entries = items.map { item in
            var entry = Entry(track: item.track)
            if let file = finished[item.id] {
                entry.quality = file.quality
                entry.provider = file.provider
                entry.duration = file.duration
                entry.fileName = file.fileName
                entry.bytes = file.bytes
            } else if case .failed(let message) = item.state {
                entry.failure = message
            }
            return entry
        }
        saving = Task.detached(priority: .utility) { [indexURL, saving] in
            await saving?.value
            try? JSONEncoder().encode(entries).write(to: indexURL, options: .atomic)
        }
    }
}
