import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings rows that save the library to a file and bring it back.
struct BackupGroup: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var backup: BackupFile?
    @State private var shareURL: URL?
    @State private var isRestoring = false
    @State private var isRestoringDrive = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
        ConnectedGroup(
            title: "Library", footer: "A backup holds your likes, playlists, saved albums and artists, history, and settings. Logins and addons are left out. Share Backup sends the file anywhere, including Google Drive."
        ) {
            Button { navigator.open(.importing) } label: { row("Import Playlists", symbol: "square.and.arrow.down") }
            Button { backup = BackupFile(LibraryBackup(services.library)) } label: { row("Back Up", symbol: "arrow.up.doc") }
            Button { shareURL = BackupShareFile.write(LibraryBackup(services.library)) } label: { row("Share Backup", symbol: "square.and.arrow.up") }
            Button { isRestoring = true } label: { row("Restore", symbol: "arrow.down.doc") }
        }
        ConnectedGroup(
            title: "Google Drive",
            footer: driveFooter
        ) {
            Button { shareURL = BackupShareFile.write(LibraryBackup(services.library), drive: true) } label: {
                row("Back Up to Google Drive", symbol: "arrow.up.to.line.compact")
            }
            Button { isRestoringDrive = true } label: { row("Restore from Google Drive", symbol: "arrow.down.to.line.compact") }
        }
        }
        .buttonStyle(.plain)
        .fileExporter(
            isPresented: Binding { backup != nil } set: { if !$0 { backup = nil } }, document: backup, contentType: .json,
            defaultFilename: "LastWave \(Date.now.formatted(.iso8601.year().month().day()))"
        ) { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        // On a view of its own, since one view can only present one file dialog.
        .background {
            Color.clear.fileImporter(isPresented: $isRestoringDrive, allowedContentTypes: [.json]) { result in
                do {
                    let backup = try LibraryBackup(contentsOf: result.get())
                    services.library.merge(backup)
                    message = "Your Google Drive backup is back in the library."
                } catch {
                    message = error.localizedDescription
                }
            }
        }
        .background {
            Color.clear.fileImporter(isPresented: $isRestoring, allowedContentTypes: [.json]) { result in
                do {
                    let backup = try LibraryBackup(contentsOf: result.get())
                    services.library.merge(backup)
                    message = "Your backup is back in the library."
                } catch {
                    message = error.localizedDescription
                }
            }
        }
        .sheet(item: Binding { shareURL.map(ShareItem.init) } set: { if $0 == nil { shareURL = nil } }) { item in
            ShareSheet(url: item.url) { completed in
                if completed, item.url.lastPathComponent.contains("Drive") {
                    services.settings.lastDriveBackup = Date.now.formatted(date: .abbreviated, time: .shortened)
                }
            }
        }
        .alert(message ?? "", isPresented: Binding { message != nil } set: { if !$0 { message = nil } }) {}
    }

    private var driveFooter: String {
        let last = services.settings.lastDriveBackup
        let base = "LastWave has no Google sign-in of its own, so backup goes through the share sheet: pick Google Drive there and choose a folder. Restore opens the file picker, where Google Drive appears if its app is installed. Nothing is uploaded automatically."
        return last.isEmpty ? base : base + " Last Drive backup shared \(last)."
    }

    private func row(_ title: String, symbol: String) -> some View {
        ValueRow(title: title) { Image(systemName: symbol).foregroundStyle(Color.waveSecondary).accessibilityHidden(true) }
    }
}

struct BackupFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let backup: LibraryBackup

    init(_ backup: LibraryBackup) { self.backup = backup }

    init(configuration: ReadConfiguration) throws {
        backup = try LibraryBackup(data: configuration.file.regularFileContents ?? Data())
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try JSONEncoder().encode(BackupEnvelope(library: backup, settings: SettingsSnapshot.capture())))
    }
}

extension LibraryBackup {
    @MainActor
    init(_ library: any LibraryStoring) {
        self.init(
            liked: library.liked, playlists: library.playlists, savedAlbums: library.savedAlbums, savedArtists: library.savedArtists,
            history: library.history
        )
    }

    init(contentsOf url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        try self.init(data: Data(contentsOf: url))
    }

    init(data: Data) throws {
        if let envelope = try? JSONDecoder().decode(BackupEnvelope.self, from: data) {
            if let snapshot = envelope.settings { SettingsSnapshot.restore(snapshot) }
            guard envelope.library.version == 1 else { throw LastWaveError.invalidInput("This backup is from a newer version of LastWave.") }
            self = envelope.library
            return
        }
        guard let backup = try? JSONDecoder().decode(LibraryBackup.self, from: data) else {
            throw LastWaveError.invalidInput("This file is not a LastWave backup.")
        }
        guard backup.version == 1 else { throw LastWaveError.invalidInput("This backup is from a newer version of LastWave.") }
        self = backup
    }
}

private struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    var onComplete: (Bool) -> Void = { _ in }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onComplete(completed) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Writes a backup to a temp file for the share sheet (Drive, Files, AirDrop).
enum BackupShareFile {
    static func write(_ backup: LibraryBackup, drive: Bool = false) -> URL? {
        let name = "LastWave \(drive ? "Drive " : "")Backup \(Date.now.formatted(.iso8601.year().month().day())).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard let data = try? JSONEncoder().encode(BackupEnvelope(library: backup, settings: SettingsSnapshot.capture())),
              (try? data.write(to: url)) != nil else { return nil }
        return url
    }
}

/// New backups wrap the library with a settings snapshot; old plain
/// LibraryBackup files still restore (see LibraryBackup.init(data:)).
struct BackupEnvelope: Codable {
    var library: LibraryBackup
    var settings: [String: String]?
}

/// Known preference keys as strings, so restore needs no schema migration.
/// Logins, tokens and addons are never included.
enum SettingsSnapshot {
    static let keys = [
        "appearance", "wifiQuality", "cellularQuality", "downloadQuality", "downloadsOnCellular",
        "smartCacheEnabled", "smartCacheCapMB", "playCacheEnabled", "playCacheCapMB", "autoplay", "transition", "crossfade",
        "matchesBeats", "automixIntensity", "normalizeLoudness", "loudnessLevel", "showRomanizedLyrics",
        "translatesLyrics", "lyricsLanguage", "showsLyricLine", "showsCanvas", "canvasMotion", "gesturePlayer",
        "vocalCut", "stereoWidth", "liveActivities", "headphoneAutoApply",
        "accentIntensity", "iconThemeLinked", "colorTheme", "accentTheme", "artworkCorner", "playerBackground", "tabBarLabels", "reduceTransparency",
        "framelessPlayer", "hideStatusBarInPlayer",
        "lyricsProviderMode", "lyricsProviderOrder", "lyricsDisabledProviders", "lyricsStyle", "lyricsAlignment",
        "miniLyricFont", "lyricsFont", "appFont", "directSource", "homeSectionOrder", "homeHiddenSections", "showSpeedDial", "hideCategoryChips", "hideRecents", "hideVideosFromHome", "hideTopPicks", "hideFindYourMood", "squareVideoThumbnails", "playNextOnSwipe", "dontRepeatCurrentSession", "hideVolumeBar", "hidePlayerHandle", "keepScreenOn", "hideStatusBar", "showQueueHistory25", "hideSongStatus", "filterNonMusic", "localFolderAutoSync", "appleMusicLibrary", "smartAudioAlignment", "bestPartButton", "statsForNerds", "diagnosticLog", "shareAppUsage", "shareDiagnosticLog", "lyricsTranslationTogether", "contributeLyrics", "saveEnhancedLyricsWithDownloads", "tempo", "pitchSemitones", "parametricEnabled", "parametricPreamp",
    ]

    static func capture(store: UserDefaults = .standard) -> [String: String] {
        var out: [String: String] = [:]
        let bools: Set<String> = ["downloadsOnCellular", "smartCacheEnabled", "playCacheEnabled", "autoplay", "matchesBeats",
            "normalizeLoudness", "showRomanizedLyrics", "translatesLyrics", "showsLyricLine", "showsCanvas", "canvasMotion",
            "gesturePlayer", "liveActivities", "headphoneAutoApply", "iconThemeLinked", "reduceTransparency",
            "framelessPlayer", "hideStatusBarInPlayer", "lyricsTranslationTogether", "contributeLyrics",
            "saveEnhancedLyricsWithDownloads", "playNextOnSwipe", "dontRepeatCurrentSession", "hideVolumeBar", "hidePlayerHandle", "keepScreenOn", "hideStatusBar", "showQueueHistory25", "hideSongStatus", "filterNonMusic", "localFolderAutoSync", "appleMusicLibrary", "smartAudioAlignment", "bestPartButton", "statsForNerds", "diagnosticLog", "shareAppUsage", "shareDiagnosticLog", "parametricEnabled", "showSpeedDial", "hideCategoryChips", "hideRecents", "hideVideosFromHome", "hideTopPicks", "hideFindYourMood", "squareVideoThumbnails"]
        for key in keys where store.object(forKey: key) != nil {
            if bools.contains(key) { out[key] = "\(store.bool(forKey: key))" }
            else if let list = store.stringArray(forKey: key) { out[key] = list.joined(separator: ",") }
            else { out[key] = "\(store.object(forKey: key)!)" }
        }
        return out
    }

    static func restore(_ snapshot: [String: String], store: UserDefaults = .standard) {
        for (key, value) in snapshot where keys.contains(key) {
            if let bool = Bool(value) { store.set(bool, forKey: key) }
            else if let int = Int(value), ["smartCacheCapMB", "playCacheCapMB"].contains(key) { store.set(int, forKey: key) }
            else if let double = Double(value), ["crossfade", "vocalCut", "stereoWidth", "tempo", "pitchSemitones", "parametricPreamp"].contains(key) { store.set(double, forKey: key) }
            else if ["lyricsProviderOrder", "lyricsDisabledProviders", "homeSectionOrder", "homeHiddenSections"].contains(key) {
                store.set(value.isEmpty ? [] : value.split(separator: ",").map(String.init), forKey: key)
            }
            else { store.set(value, forKey: key) }
        }
        WaveTheme.reload()
    }
}
