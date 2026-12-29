import Foundation
import Observation

/// BitChord-style play cache: a song that was streamed is kept on disk, so it
/// plays again offline without an explicit download. The file is assembled from
/// the very pieces the player streamed (see `StreamedMedia.assemble`), so caching
/// a song that played through costs no second download; only pieces the player
/// never reached are fetched, at background priority.
///
/// Explicit downloads live in `DownloadManager`, a separate folder this cache
/// never touches, so eviction here can never remove a download.
@MainActor
@Observable
final class PlayCache {
    struct Entry: Codable {
        var track: Track
        var quality: StreamQuality
        var provider: String
        var duration: TimeInterval?
        var fileName: String
        var bytes: Int64
        var lastPlayed: Date
    }

    private(set) var entries: [Track.ID: Entry] = [:]
    /// Songs being written right now, so the UI can say "caching".
    private(set) var caching: Set<Track.ID> = []

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var running: [Track.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(
        settings: AppSettings,
        folder: URL = .documentsDirectory.appending(path: "CachedSongs")
    ) {
        self.settings = settings
        self.folder = folder
        prepareFolder()
        restore()
        prune()
    }

    /// Where cached songs live; visible in Files under LastWave.
    var folderURL: URL { folder }
    var count: Int { entries.count }
    var totalBytes: Int64 { entries.values.reduce(0) { $0 + $1.bytes } }
    var capBytes: Int64 { Int64(settings.playCacheCapMB) * 1_000_000 }

    func isCached(_ trackID: Track.ID) -> Bool {
        guard let entry = entries[trackID] else { return false }
        return FileManager.default.fileExists(atPath: songURL(entry.fileName).path)
    }

    /// The cached file as a playable stream, or nil. A hit counts as a play for LRU.
    func localStream(for trackID: Track.ID) -> AudioStream? {
        guard var entry = entries[trackID] else { return nil }
        let url = songURL(entry.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            entries[trackID] = nil
            save()
            return nil
        }
        entry.lastPlayed = .now
        entries[trackID] = entry
        save()
        return AudioStream(source: .file(url), quality: entry.quality, provider: entry.provider, duration: entry.duration)
    }

    /// Keeps a song that is actually playing. `media` is the player's own streamed
    /// media, so already-heard pieces come from the piece cache, not the network.
    /// HLS has no media object (the system renders it), so it is never cached.
    func cache(_ track: Track, stream: AudioStream, media: StreamedMedia?) {
        guard settings.playCacheEnabled, track.podcast == nil, !isCached(track.id),
              running[track.id] == nil, let media else { return }
        if case .file = stream.source { return }
        caching.insert(track.id)
        running[track.id] = Task(priority: .background) { [weak self] in
            await self?.store(track, stream: stream, media: media)
        }
    }

    func clear() {
        for task in running.values { task.cancel() }
        running = [:]
        caching = []
        for entry in entries.values { try? FileManager.default.removeItem(at: songURL(entry.fileName)) }
        entries = [:]
        save()
    }

    func remove(_ trackID: Track.ID) {
        running.removeValue(forKey: trackID)?.cancel()
        caching.remove(trackID)
        if let entry = entries.removeValue(forKey: trackID) {
            try? FileManager.default.removeItem(at: songURL(entry.fileName))
        }
        save()
    }

    /// Least recently played first, until the cache fits its cap. Downloads are
    /// in another folder and are never candidates here.
    func prune() {
        let cap = capBytes
        guard cap > 0 else { return }
        var total = totalBytes
        for entry in entries.values.sorted(by: { $0.lastPlayed < $1.lastPlayed }) where total > cap {
            total -= entry.bytes
            remove(entry.track.id)
        }
    }

    private func store(_ track: Track, stream: AudioStream, media: StreamedMedia) async {
        defer {
            running[track.id] = nil
            caching.remove(track.id)
        }
        let partial = partialFolder.appending(path: "\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: partial) }
        do {
            try await media.assemble(to: partial)
            guard !Task.isCancelled, settings.playCacheEnabled else { return }
            guard let kind = MediaTransfer.fileExtension(of: partial) else { return }
            let bytes = Int64(try partial.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            guard bytes > 0, bytes <= capBytes else { return }
            let name = "\(UUID().uuidString).\(kind)"
            try FileManager.default.moveItem(at: partial, to: songURL(name))
            entries[track.id] = Entry(
                track: track, quality: stream.quality, provider: stream.provider,
                duration: stream.duration, fileName: name, bytes: bytes, lastPlayed: .now
            )
            save()
            prune()
        } catch {
            // A song that could not be kept simply streams again next time.
        }
    }

    // MARK: Disk

    private var songsFolder: URL { folder.appending(path: "Songs") }
    private var partialFolder: URL { folder.appending(path: "Partial") }
    private var indexURL: URL { folder.appending(path: "index.json") }
    private func songURL(_ name: String) -> URL { songsFolder.appending(path: name) }

    private func prepareFolder() {
        let files = FileManager.default
        // One-time move from Application Support so the folder shows in Files.
        let legacy = URL.applicationSupportDirectory.appending(path: "PlayCache")
        if legacy.path != folder.path, files.fileExists(atPath: legacy.path),
           !files.fileExists(atPath: folder.path) {
            try? files.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? files.moveItem(at: legacy, to: folder)
        }
        try? files.removeItem(at: partialFolder)
        try? files.createDirectory(at: songsFolder, withIntermediateDirectories: true)
        try? files.createDirectory(at: partialFolder, withIntermediateDirectories: true)
        // Everything here can be streamed again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try? folder.setResourceValues(values)
    }

    private func restore() {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? JSONDecoder().decode([Entry].self, from: data)
        else { return }
        for entry in saved where FileManager.default.fileExists(atPath: songURL(entry.fileName).path) {
            entries[entry.track.id] = entry
        }
        let known = Set(entries.values.map(\.fileName))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: songsFolder.path)) ?? [] where !known.contains(name) {
            try? FileManager.default.removeItem(at: songURL(name))
        }
    }

    private func save() {
        let saved = Array(entries.values)
        saving = Task.detached(priority: .utility) { [indexURL, saving] in
            await saving?.value
            try? JSONEncoder().encode(saved).write(to: indexURL, options: .atomic)
        }
    }
}
