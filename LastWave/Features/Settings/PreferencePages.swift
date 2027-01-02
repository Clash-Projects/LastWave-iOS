import MediaPlayer
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Content Preferences

struct ContentPreferencesGroup: View {
    let settings: AppSettings

    var body: some View {
        AppleGroup(title: "Home", footer: "Customize Home reorders every section and hides the ones you do not want. The switches below are quick ways to hide single sections.") {
            RouteRow(title: "Customize Home", value: "\(settings.homeSectionOrder.count - settings.homeHiddenSections.count) shown", route: .customizeHome)
            Toggle("Speed Dial", isOn: Binding(get: { settings.showSpeedDial }, set: { settings.showSpeedDial = $0 })).waveToggle()
            Toggle("Hide Category Chips", isOn: Binding(get: { settings.hideCategoryChips }, set: { settings.hideCategoryChips = $0 })).waveToggle()
            Toggle("Hide Recents", isOn: Binding(get: { settings.hideRecents }, set: { settings.hideRecents = $0 })).waveToggle()
            Toggle("Hide Videos from Home", isOn: Binding(get: { settings.hideVideosFromHome }, set: { settings.hideVideosFromHome = $0 })).waveToggle()
            Toggle("Hide Top Picks", isOn: Binding(get: { settings.hideTopPicks }, set: { settings.hideTopPicks = $0 })).waveToggle()
            Toggle("Hide Find Your Mood", isOn: Binding(get: { settings.hideFindYourMood }, set: { settings.hideFindYourMood = $0 })).waveToggle()
        }
        AppleGroup(title: "Thumbnails", footer: "Off shows video thumbnails in 16:9 instead of square in Home shelves.") {
            Toggle("Square Video Thumbnails", isOn: Binding(get: { settings.squareVideoThumbnails }, set: { settings.squareVideoThumbnails = $0 })).waveToggle()
        }
    }
}

/// Drag to reorder Home sections; the eye shows or hides each one.
struct CustomizeHomeView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let settings = services.settings
        List {
            Section {
                ForEach(settings.homeSectionOrder) { section in
                    HStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(Color.waveSecondary)
                            .accessibilityHidden(true)
                        Text(section.title)
                        Spacer(minLength: 0)
                        Button(settings.homeHiddenSections.contains(section) ? "Show \(section.title)" : "Hide \(section.title)",
                               systemImage: settings.homeHiddenSections.contains(section) ? "eye.slash" : "eye") {
                            if settings.homeHiddenSections.contains(section) {
                                settings.homeHiddenSections.removeAll { $0 == section }
                            } else {
                                settings.homeHiddenSections.append(section)
                            }
                        }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(settings.homeHiddenSections.contains(section) ? Color.waveSecondary : Color.waveAccent)
                    }
                    .opacity(settings.homeHiddenSections.contains(section) ? 0.45 : 1)
                }
                .onMove { source, destination in
                    settings.homeSectionOrder.move(fromOffsets: source, toOffset: destination)
                }
            } footer: {
                Text("Drag to reorder. Hidden sections stay out of Home until you show them again.")
            }
            Section {
                Button("Reset Home Layout", role: .destructive) {
                    settings.homeSectionOrder = HomeSection.allCases
                    settings.homeHiddenSections = []
                    settings.showSpeedDial = true
                    settings.hideCategoryChips = false
                    settings.hideRecents = false
                    settings.hideVideosFromHome = false
                    settings.hideTopPicks = false
                    settings.hideFindYourMood = false
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Customize Home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

// MARK: - Storage

struct StorageGroup: View {
    let settings: AppSettings
    @Environment(AppServices.self) private var services
    @State private var isPickingFolder = false
    @State private var shareURL: URL?
    @State private var note: String?

    var body: some View {
        AppleGroup(title: "Song Cache", footer: "Songs you stream are kept in Files under LastWave, in the CachedSongs folder, so they play again offline. Least recently played songs are removed past the limit; downloads are never removed.") {
            RouteRow(title: "Cached Songs",
                     value: "\(services.playCache.count.formatted()) · \(services.playCache.totalBytes.formatted(.byteCount(style: .file)))",
                     route: .cachedSongs)
            Button {
                shareURL = services.playCache.folderURL
            } label: {
                ValueRow(title: "Show Cached Folder") {
                    Image(systemName: "folder").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Song Cache Limit")
                    Spacer(minLength: 0)
                    Text(Int64(settings.playCacheCapMB) * 1_000_000, format: .byteCount(style: .file))
                        .foregroundStyle(Color.waveSecondary)
                }
                Slider(
                    value: Binding(get: { Double(settings.playCacheCapMB) }, set: { settings.playCacheCapMB = Int($0) }),
                    in: 256...10240, step: 256
                )
                .tint(Color.waveAccent)
                .accessibilityLabel("Song Cache Limit")
                .onChange(of: settings.playCacheCapMB) { services.playCache.prune() }
            }
            if services.playCache.count > 0 {
                Button("Clear Song Cache", role: .destructive) {
                    services.playCache.clear()
                    note = "Song cache cleared."
                }
            }
        }
        AppleGroup(title: "Local Music", footer: "Pick a folder in Files and new songs in it import themselves on launch and when you sync now. iOS cannot watch a folder live, so a file added while LastWave is open appears at the next sync. Filter Non-Music skips voice memos, ringtones and short untagged clips.") {
            RouteRow(title: "Local Music",
                     value: "\(services.localMusic.tracks.count.formatted()) · \(services.localMusic.totalBytes.formatted(.byteCount(style: .file)))",
                     route: .localMusic)
            ValueRow(title: "Local Music Folder") {
                Text(services.localMusic.syncedFolderName ?? "None").foregroundStyle(Color.waveSecondary)
            }
            Button(services.localMusic.syncedFolderName == nil ? "Choose Folder in Files" : "Change Folder") {
                isPickingFolder = true
            }
            Toggle("Auto-Sync Folder", isOn: Binding(get: { settings.localFolderAutoSync }, set: { settings.localFolderAutoSync = $0 })).waveToggle()
                .onChange(of: settings.localFolderAutoSync) { _, on in
                    if on { Task { await services.localMusic.syncNow(filterNonMusic: settings.filterNonMusic) } }
                }
            if services.localMusic.syncedFolderName != nil {
                Button("Sync Now") {
                    Task { await services.localMusic.syncNow(filterNonMusic: settings.filterNonMusic) }
                }
                Button("Stop Syncing This Folder", role: .destructive) {
                    services.localMusic.clearSyncFolder()
                    settings.localFolderAutoSync = false
                }
            }
            Toggle("Filter Non-Music", isOn: Binding(get: { settings.filterNonMusic }, set: { settings.filterNonMusic = $0 })).waveToggle()
            if let importNote = services.localMusic.importNote {
                Text(importNote).font(.footnote).foregroundStyle(Color.waveSecondary)
            }
        }
        AppleGroup(title: "Apple Music Library", footer: "Shows songs already in your device music library. They play through the system music player; cloud or protected songs may need the Music app or a subscription.") {
            Toggle("Apple Music Library", isOn: Binding(get: { settings.appleMusicLibrary }, set: { settings.appleMusicLibrary = $0 })).waveToggle()
            if settings.appleMusicLibrary {
                RouteRow(title: "Songs on This Device", value: "Open", route: .appleMusicLibrary)
            }
        }
        AppleGroup(title: "Images", footer: "Cover images saved for offline use. Clearing them does not remove downloads; covers fetch again when online.") {
            ValueRow(title: "Image Cache") {
                Text(ArtworkLoader.shared.imageCacheBytes, format: .byteCount(style: .file))
                    .foregroundStyle(Color.waveSecondary)
            }
            Button("Clear Image Cache", role: .destructive) {
                ArtworkLoader.shared.clearImageCache()
                note = "Image cache cleared."
            }
        }
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                settings.localFolderAutoSync = true
                Task { await services.localMusic.setSyncFolder(url, filterNonMusic: settings.filterNonMusic) }
            }
        }
        .background {
            Color.clear.sheet(item: Binding { shareURL.map(PrefShareItem.init) } set: { if $0 == nil { shareURL = nil } }) { item in
                PrefShareSheet(url: item.url)
            }
        }
        .alert(note ?? "", isPresented: Binding { note != nil } set: { if !$0 { note = nil } }) {}
    }
}

struct CachedSongsView: View {
    @Environment(AppServices.self) private var services

    private var entries: [PlayCache.Entry] {
        services.playCache.entries.values.sorted { $0.lastPlayed > $1.lastPlayed }
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("No Cached Songs", systemImage: "internaldrive")
                } description: {
                    Text("Songs you stream are kept here for offline replay, up to your song cache limit.")
                }
            } else {
                List {
                    Section {
                        ForEach(entries, id: \.track.id) { entry in
                            TrackRow(track: entry.track) {
                                services.player.play(entries.map(\.track), startingAt: entries.firstIndex { $0.track.id == entry.track.id } ?? 0)
                            }
                            .bareListRow()
                        }
                        .onDelete { offsets in
                            for offset in offsets { services.playCache.remove(entries[offset].track.id) }
                        }
                    } header: {
                        Text("\(entries.count.formatted()) songs · \(services.playCache.totalBytes.formatted(.byteCount(style: .file)))")
                    } footer: {
                        Text("Swipe to remove one, or clear them all in Storage. Downloads are separate and are not touched.")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .wavePage()
        .navigationTitle("Cached Songs")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AppleMusicLibraryView: View {
    @Environment(AppServices.self) private var services
    @State private var status = MPMediaLibrary.authorizationStatus()
    @State private var songs: [MPMediaItem] = []
    @State private var playingID: MPMediaEntityPersistentID?

    var body: some View {
        Group {
            switch status {
            case .authorized:
                if songs.isEmpty {
                    ContentUnavailableView {
                        Label("No Songs on This Device", systemImage: "music.note.list")
                    } description: {
                        Text("Songs downloaded in the Music app will show here.")
                    }
                } else {
                    List(songs, id: \.persistentID) { song in
                        Button {
                            play(song)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: playingID == song.persistentID ? "speaker.wave.2.fill" : "music.note")
                                    .foregroundStyle(Color.waveAccent)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(song.title ?? "Unknown Title").lineLimit(1)
                                    Text([song.artist, song.albumTitle].compactMap { $0 }.joined(separator: " · "))
                                        .font(.subheadline)
                                        .foregroundStyle(Color.waveSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if song.isCloudItem {
                                    Text("Cloud").font(.caption).foregroundStyle(Color.waveSecondary)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            case .denied, .restricted:
                ContentUnavailableView {
                    Label("Music Library Access Is Off", systemImage: "lock")
                } description: {
                    Text("Allow Media & Apple Music for LastWave in iOS Settings to see songs on this device.")
                }
            default:
                ContentUnavailableView {
                    Label("Apple Music Library", systemImage: "music.note.list")
                } description: {
                    Text("LastWave can show and play songs already in your device music library.")
                } actions: {
                    Button("Allow Access") {
                        MPMediaLibrary.requestAuthorization { newStatus in
                            Task { @MainActor in
                                status = newStatus
                                load()
                            }
                        }
                    }
                    .prominentAction()
                }
            }
        }
        .wavePage()
        .navigationTitle("Apple Music Library")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { load() }
    }

    private func load() {
        status = MPMediaLibrary.authorizationStatus()
        guard status == .authorized else { return }
        songs = MPMediaQuery.songs().items ?? []
    }

    private func play(_ song: MPMediaItem) {
        services.player.pause()
        let player = MPMusicPlayerController.applicationMusicPlayer
        player.setQueue(with: MPMediaItemCollection(items: songs))
        player.nowPlayingItem = song
        player.play()
        playingID = song.persistentID
    }
}

// MARK: - Miscellaneous

struct MiscellaneousGroup: View {
    let settings: AppSettings

    var body: some View {
        AppleGroup(title: "Queue", footer: "Play Next on Swipe makes a full swipe right on a song queue it next. Don't Repeat Current Session keeps radio and autoplay from bringing back songs you already heard since opening the app. Queue History shows the last 25 played songs above Playing Next.") {
            Toggle("Play Next on Swipe", isOn: Binding(get: { settings.playNextOnSwipe }, set: { settings.playNextOnSwipe = $0 })).waveToggle()
            Toggle("Don't Repeat Current Session", isOn: Binding(get: { settings.dontRepeatCurrentSession }, set: { settings.dontRepeatCurrentSession = $0 })).waveToggle()
            Toggle("Show Queue History (25)", isOn: Binding(get: { settings.showQueueHistory25 }, set: { settings.showQueueHistory25 = $0 })).waveToggle()
        }
        AppleGroup(title: "Player", footer: "Hide Song Status removes the quality pill and cached/download badges. Keep Screen On holds the display awake while a song is playing.") {
            Toggle("Hide Volume Bar", isOn: Binding(get: { settings.hideVolumeBar }, set: { settings.hideVolumeBar = $0 })).waveToggle()
            Toggle("Hide Player Handle", isOn: Binding(get: { settings.hidePlayerHandle }, set: { settings.hidePlayerHandle = $0 })).waveToggle()
            Toggle("Hide Song Status", isOn: Binding(get: { settings.hideSongStatus }, set: { settings.hideSongStatus = $0 })).waveToggle()
            Toggle("Keep Screen On", isOn: Binding(get: { settings.keepScreenOn }, set: { settings.keepScreenOn = $0 })).waveToggle()
            Toggle("Hide Status Bar", isOn: Binding(get: { settings.hideStatusBar }, set: { settings.hideStatusBar = $0 })).waveToggle()
        }
    }
}

// MARK: - Advanced (experimental)

struct AdvancedGroup: View {
    let settings: AppSettings
    @Environment(AppServices.self) private var services
    @State private var shareURL: URL?

    var body: some View {
        AppleGroup(title: "Experimental", footer: "Smart Audio Alignment beat-aligns Automix blends. Best Part adds a player button that analyses the song's energy and jumps to its loudest sustained stretch — an estimate, and the first tap on a streamed song may take a few seconds. Stats for Nerds shows codec, provider and queue position in the player.") {
            Toggle("Smart Audio Alignment", isOn: Binding(get: { settings.smartAudioAlignment }, set: { settings.smartAudioAlignment = $0 })).waveToggle()
            Toggle("Best Part Button", isOn: Binding(get: { settings.bestPartButton }, set: { settings.bestPartButton = $0 })).waveToggle()
            Toggle("Stats for Nerds", isOn: Binding(get: { settings.statsForNerds }, set: { settings.statsForNerds = $0 })).waveToggle()
        }
        AppleGroup(title: "Diagnostics", footer: "The diagnostic log stays on this device. Nothing is sent anywhere automatically: sharing only happens when you tap Share and pick where it goes. Share App Usage adds a short summary (plays, cache sizes, version) to the shared file.") {
            Toggle("Diagnostic Log", isOn: Binding(get: { settings.diagnosticLog }, set: { settings.diagnosticLog = $0 })).waveToggle()
                .onChange(of: settings.diagnosticLog) { _, on in
                    if on { DiagnosticLog.record("Diagnostic log turned on", force: true) }
                }
            RouteRow(title: "View Diagnostic Log", value: DiagnosticLog.byteCount.formatted(.byteCount(style: .file)), route: .diagnosticLog)
            Toggle("Share App Usage", isOn: Binding(get: { settings.shareAppUsage }, set: { settings.shareAppUsage = $0 })).waveToggle()
            Toggle("Share Diagnostic Log", isOn: Binding(get: { settings.shareDiagnosticLog }, set: { settings.shareDiagnosticLog = $0 })).waveToggle()
            if settings.shareDiagnosticLog {
                Button("Share Diagnostic Log…") {
                    shareURL = DiagnosticLog.shareFile(usageSummary: settings.shareAppUsage ? usageSummary : nil)
                }
            }
        }
        .sheet(item: Binding { shareURL.map(PrefShareItem.init) } set: { if $0 == nil { shareURL = nil } }) { item in
            PrefShareSheet(url: item.url)
        }
    }

    private var usageSummary: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return """
        LastWave \(version) (\(build))
        Liked songs: \(services.library.liked.count)
        History entries: \(services.library.history.count)
        Cached songs: \(services.playCache.count) (\(services.playCache.totalBytes.formatted(.byteCount(style: .file))))
        Local music: \(services.localMusic.tracks.count) (\(services.localMusic.totalBytes.formatted(.byteCount(style: .file))))
        Image cache: \(ArtworkLoader.shared.imageCacheBytes.formatted(.byteCount(style: .file)))
        """
    }
}

/// A small local log file for diagnosing problems. On-device only;
/// it leaves the phone only through the share sheet, by hand.
enum DiagnosticLog {
    static var fileURL: URL { URL.documentsDirectory.appending(path: "DiagnosticLog.txt") }

    static var byteCount: Int64 {
        Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static func record(_ message: String, force: Bool = false) {
        guard force || UserDefaults.standard.bool(forKey: "diagnosticLog") else { return }
        let stamp = Date.now.formatted(.iso8601)
        let line = "[\(stamp)] \(message)\n"
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: fileURL, options: .atomic)
        }
        // Keep the last ~256 KB.
        if byteCount > 512_000, let data = try? Data(contentsOf: fileURL) {
            try? data.suffix(256_000).write(to: fileURL, options: .atomic)
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func text() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    }

    /// A shareable copy, with the usage summary on top when asked.
    static func shareFile(usageSummary: String?) -> URL {
        var body = ""
        if let usageSummary {
            body += "App usage summary\n\(usageSummary)\n\n"
        }
        body += text().isEmpty ? "Diagnostic log is empty.\n" : text()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LastWave Diagnostic Log.txt")
        try? Data(body.utf8).write(to: url, options: .atomic)
        return url
    }
}

struct DiagnosticLogView: View {
    @State private var text = DiagnosticLog.text()

    var body: some View {
        Group {
            if text.isEmpty {
                ContentUnavailableView {
                    Label("Log Is Empty", systemImage: "doc.text")
                } description: {
                    Text("Turn on Diagnostic Log in Advanced and LastWave will note launches and problems here, on this device only.")
                }
            } else {
                ScrollView {
                    Text(text)
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Metrics.margin)
                        .textSelection(.enabled)
                }
            }
        }
        .wavePage()
        .navigationTitle("Diagnostic Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear", role: .destructive) {
                    DiagnosticLog.clear()
                    text = ""
                }
                .disabled(text.isEmpty)
            }
        }
        .onAppear { text = DiagnosticLog.text() }
    }
}

// MARK: - Sharing

private struct PrefShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct PrefShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
