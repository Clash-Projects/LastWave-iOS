import AVFoundation
import Foundation
import Observation

/// Where imported local files live, and how a local track finds its file.
/// A local track's ID is `local:<file name>`, so the player needs no
/// store lookup and a restored queue still plays offline.
enum LocalMusicFiles {
    static var folder: URL {
        URL.documentsDirectory.appending(path: "LocalMusic")
    }

    static func url(for track: Track) -> URL? {
        guard track.id.hasPrefix("local:") else { return nil }
        let name = String(track.id.dropFirst("local:".count))
        guard !name.isEmpty, !name.contains("/") else { return nil }
        let url = folder.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func stream(for track: Track) -> AudioStream? {
        guard let url = url(for: track) else { return nil }
        let codec: StreamQuality.Codec = switch url.pathExtension.lowercased() {
        case "flac": .flac
        case "m4a", "aac", "alac": .alac
        case "mp3": .mp3
        case "opus", "ogg": .opus
        default: .unknown
        }
        return AudioStream(
            source: .file(url),
            quality: StreamQuality(codec: codec),
            provider: "Local file",
            duration: track.duration
        )
    }
}

extension Track {
    var isLocal: Bool { id.hasPrefix("local:") }
}

/// Songs imported from Files: copied into the app, with their metadata
/// and artwork, playable offline like downloads.
@MainActor
@Observable
final class LocalMusicStore {
    private(set) var tracks: [Track] = []
    private(set) var isImporting = false
    var importNote: String?
    /// Name of the Files folder being auto-synced, if one is chosen.
    private(set) var syncedFolderName: String? = UserDefaults.standard.string(forKey: "localSyncFolderName")

    private let folder: URL
    private var indexURL: URL { folder.appending(path: "index.json") }

    init(folder: URL = LocalMusicFiles.folder) {
        self.folder = folder
        // One-time move from Application Support so it shows in Files.
        let legacy = URL.applicationSupportDirectory.appending(path: "LocalMusic")
        if folder == LocalMusicFiles.folder, legacy.path != folder.path,
           FileManager.default.fileExists(atPath: legacy.path),
           !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.moveItem(at: legacy, to: folder)
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([Track].self, from: data) {
            tracks = saved.filter { LocalMusicFiles.url(for: $0) != nil }
        }
    }

    var totalBytes: Int64 {
        tracks.reduce(0) { total, track in
            total + ((try? LocalMusicFiles.url(for: track)?.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0)
        }
    }

    /// Copies the picked files in; security-scoped URLs from Files are
    /// opened only for the copy, so playback never depends on them.
    func importFiles(_ urls: [URL], filterNonMusic: Bool = true) async {
        guard !urls.isEmpty else { return }
        isImporting = true
        importNote = nil
        var added = 0
        var failed = 0
        var skipped = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased()
                let name = "\(UUID().uuidString).\(ext)"
                let destination = folder.appending(path: name)
                try FileManager.default.copyItem(at: url, to: destination)
                let track = await Self.track(for: destination, name: name, fallbackTitle: url.deletingPathExtension().lastPathComponent)
                if filterNonMusic, Self.isNonMusic(track) {
                    try? FileManager.default.removeItem(at: destination)
                    if let artwork = track.artworkURL, artwork.isFileURL {
                        try? FileManager.default.removeItem(at: artwork)
                    }
                    skipped += 1
                    continue
                }
                tracks.insert(track, at: 0)
                added += 1
            } catch {
                failed += 1
            }
        }
        save()
        isImporting = false
        importNote = switch (added, failed, skipped) {
        case (0, 0, let skipped) where skipped > 0: "No music found — \(skipped) non-music file\(skipped == 1 ? "" : "s") skipped."
        case (0, _, _): "Those files could not be imported."
        case (_, 0, 0): added == 1 ? "1 song added." : "\(added) songs added."
        case (_, 0, let skipped): "\(added) added, \(skipped) non-music skipped."
        default: "\(added) added, \(failed) could not be imported."
        }
    }

    func remove(_ track: Track) {
        tracks.removeAll { $0.id == track.id }
        if let url = LocalMusicFiles.url(for: track) { try? FileManager.default.removeItem(at: url) }
        if let artwork = track.artworkURL, artwork.isFileURL { try? FileManager.default.removeItem(at: artwork) }
        save()
    }

    /// Voice memos, ringtones and clips: very short, or untagged and
    /// short, or named like a recording.
    static func isNonMusic(_ track: Track) -> Bool {
        let title = track.title.lowercased()
        if title.contains("voice memo") || title.contains("voice recording") || title.hasPrefix("recording") {
            return true
        }
        guard let duration = track.duration else { return false }
        if duration < 30 { return true }
        let untagged = track.artists.first?.name == "Unknown Artist" && track.album == nil
        return untagged && duration < 90
    }

    // MARK: Files folder auto-sync

    /// Remembers a Files folder (security-scoped bookmark) and syncs it.
    func setSyncFolder(_ url: URL, filterNonMusic: Bool) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: "localSyncFolderBookmark")
        }
        syncedFolderName = url.lastPathComponent
        UserDefaults.standard.set(syncedFolderName, forKey: "localSyncFolderName")
        await syncFolder(at: url, filterNonMusic: filterNonMusic)
    }

    func clearSyncFolder() {
        UserDefaults.standard.removeObject(forKey: "localSyncFolderBookmark")
        UserDefaults.standard.removeObject(forKey: "localSyncFolderName")
        syncedFolderName = nil
    }

    /// Imports audio files in the synced folder that are not here yet.
    /// Runs on launch and from Storage; iOS gives no live folder watch,
    /// so new files appear on the next sync, not instantly.
    func syncNow(filterNonMusic: Bool) async {
        guard let bookmark = UserDefaults.standard.data(forKey: "localSyncFolderBookmark") else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        await syncFolder(at: url, filterNonMusic: filterNonMusic)
    }

    private var syncedKeysURL: URL { folder.appending(path: "synced.json") }

    private func syncFolder(at root: URL, filterNonMusic: Bool) async {
        let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "opus", "ogg", "alac", "caf"]
        var known = Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: syncedKeysURL))) ?? [])
        var fresh: [URL] = []
        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) {
            for case let file as URL in Array(walker) where audioExtensions.contains(file.pathExtension.lowercased()) {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let key = "\(file.lastPathComponent)|\(size)"
                if !known.contains(key) {
                    known.insert(key)
                    fresh.append(file)
                }
            }
        }
        if !fresh.isEmpty {
            await importFiles(fresh, filterNonMusic: filterNonMusic)
        } else {
            importNote = "Local folder is up to date."
        }
        if let data = try? JSONEncoder().encode(Array(known)) {
            try? data.write(to: syncedKeysURL, options: .atomic)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tracks) { try? data.write(to: indexURL, options: .atomic) }
    }

    /// Title, artist, album, duration and artwork from the file's tags;
    /// the file name stands in when tags are missing.
    private static func track(for url: URL, name: String, fallbackTitle: String) async -> Track {
        let asset = AVURLAsset(url: url)
        var title = fallbackTitle
        var artist = "Unknown Artist"
        var album: String?
        var artworkURL: URL?
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                switch item.commonKey {
                case .commonKeyTitle:
                    if let value = try? await item.load(.stringValue), !value.isEmpty { title = value }
                case .commonKeyArtist:
                    if let value = try? await item.load(.stringValue), !value.isEmpty { artist = value }
                case .commonKeyAlbumName:
                    album = try? await item.load(.stringValue)
                case .commonKeyArtwork:
                    if let data = try? await item.load(.dataValue), !data.isEmpty {
                        let file = url.deletingLastPathComponent().appending(path: "\(name)-artwork.jpg")
                        if (try? data.write(to: file, options: .atomic)) != nil { artworkURL = file }
                    }
                default: break
                }
            }
        }
        let duration = (try? await asset.load(.duration))?.seconds
        return Track(
            id: "local:\(name)",
            title: title,
            artists: [ArtistRef(id: nil, name: artist)],
            album: album.map { AlbumRef(id: nil, title: $0) },
            duration: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
            artworkURL: artworkURL
        )
    }
}
