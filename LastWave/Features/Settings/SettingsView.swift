import SwiftUI

/// Settings as folders (BitChord-style): one row per folder, each opening
/// its own subpage. Every previous setting lives in exactly one folder.
struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        WaveScrollPage {
            ProfileCard()
            UpdateBanner()
            WaveSectionTitle("Settings")
            VStack(spacing: 0) {
                ForEach(Array(SettingsFolder.allCases.enumerated()), id: \.element) { index, folder in
                    if index > 0 {
                        Divider().padding(.leading, 62).opacity(0.5)
                    }
                    Button { navigator.open(.settingsFolder(folder)) } label: {
                        HStack(spacing: 16) {
                            Image(systemName: folder.symbol)
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(Color.primary)
                                .frame(width: 28)
                                .accessibilityHidden(true)
                            Text(folder.title)
                                .foregroundStyle(Color.primary)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.waveSecondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 18)
                        .frame(minHeight: 56)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color.waveCard, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsFolderView: View {
    let folder: SettingsFolder
    @Environment(AppServices.self) private var services

    var body: some View {
        let settings = services.settings
        WaveScrollPage {
            switch folder {
            case .playback: playback(settings: settings)
            case .audio: audio(settings: settings)
            case .library: library(settings: settings)
            case .appearance: appearance(settings: settings)
            case .integrations: integrations
            case .about: AboutSection()
            }
        }
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func playback(settings: AppSettings) -> some View {
        ConnectedGroup(title: "Player", footer: "Gesture Player: swipe the cover for next or previous, double-tap or pinch it for lyrics, shake to toggle shuffle. Moving covers are short loops from Spotify when you're signed in there, otherwise from Apple Music; without a loop, the cover drifts slowly instead.") {
            Toggle("Gesture Player", isOn: Binding(get: { settings.gesturePlayer }, set: { settings.gesturePlayer = $0 })).waveToggle()
            Toggle("Moving Covers", isOn: Binding(get: { settings.showsCanvas }, set: { settings.showsCanvas = $0 })).waveToggle()
            Toggle("Cover Motion Without Canvas", isOn: Binding(get: { settings.canvasMotion }, set: { settings.canvasMotion = $0 })).waveToggle()
            Toggle("Autoplay", isOn: Binding(get: { settings.autoplay }, set: { settings.autoplay = $0 })).waveToggle()
        }
        ConnectedGroup(title: "Lyrics", footer: LyricsReadingRows.footer) { LyricsReadingRows(settings: settings) }
        ConnectedGroup(title: "Live Activities", footer: "Also in the Dynamic Island, on iPhones that have one.") {
            Toggle("Show on Lock Screen", isOn: Binding(get: { settings.liveActivities }, set: { settings.liveActivities = $0 })).waveToggle()
        }
        ConnectedGroup(title: "Siri & Shortcuts", footer: "Try: Play my liked songs in LastWave, Next song in LastWave, Open my Wrapped in LastWave.") {
            ValueRow(title: "Voice Shortcuts") {
                Image(systemName: "mic.fill").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func audio(settings: AppSettings) -> some View {
        ConnectedGroup(
            title: "Audio",
            footer: "Lossless and higher use much more data. Vocal Cut lowers centred vocals for karaoke (mid-side, not stem separation); Stereo Width widens the image. Both also live in the player menu."
        ) {
            QualityRow(title: "Wi-Fi Streaming", quality: Binding(get: { settings.wifiQuality }, set: { settings.wifiQuality = $0 }))
            QualityRow(title: "Cellular Streaming", quality: Binding(get: { settings.cellularQuality }, set: { settings.cellularQuality = $0 }))
            RouteRow(title: "Equalizer", value: equalizerSummary(settings.equalizer), route: .equalizer)
            RouteRow(title: "Headphones", value: settings.headphones.isEmpty ? "None" : settings.headphones.count.formatted(), route: .headphones)
            RouteRow(title: "Between Songs", value: settings.transition.rawValue.capitalized, route: .mixing)
            Toggle("Normalize Volume", isOn: Binding(get: { settings.normalizeLoudness }, set: { settings.normalizeLoudness = $0 })).waveToggle()
            SliderRow(title: "Vocal Cut (Karaoke)", value: Binding(get: { settings.vocalCut }, set: { settings.vocalCut = $0 }))
            SliderRow(title: "Stereo Width (Spatial)", value: Binding(get: { settings.stereoWidth }, set: { settings.stereoWidth = $0 }))
        }
    }

    @ViewBuilder
    private func library(settings: AppSettings) -> some View {
        ConnectedGroup(
            title: "Downloads",
            footer: "Smart Cache keeps your most played songs downloaded for offline listening, removing the oldest downloads past the size limit."
        ) {
            QualityRow(title: "Download Quality", quality: Binding(get: { settings.downloadQuality }, set: { settings.downloadQuality = $0 }))
            Toggle("Download over Cellular", isOn: Binding(get: { settings.downloadsOnCellular }, set: { settings.downloadsOnCellular = $0 })).waveToggle()
            Toggle("Smart Cache", isOn: Binding(get: { settings.smartCacheEnabled }, set: { settings.smartCacheEnabled = $0 })).waveToggle()
            if settings.smartCacheEnabled {
                ValueRow(title: "Cache Size Limit") {
                    Menu {
                        Picker("Cache Size Limit", selection: Binding(get: { settings.smartCacheCapMB }, set: { settings.smartCacheCapMB = $0 })) {
                            ForEach([512, 1024, 2048, 5120, 10240], id: \.self) { cap in
                                Text(Int64(cap) * 1_000_000, format: .byteCount(style: .file)).tag(cap)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(Int64(settings.smartCacheCapMB) * 1_000_000, format: .byteCount(style: .file))
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                        .foregroundStyle(Color.waveSecondary)
                    }
                }
            }
        }
        .onChange(of: settings.smartCacheEnabled) { SmartCache.refresh(services: services) }
        .onChange(of: settings.smartCacheCapMB) { SmartCache.refresh(services: services) }
        ConnectedGroup(
            title: "Play Cache",
            footer: "Songs you stream are kept on this device, so they play again offline without downloading them. Least recently played songs are removed past the size limit; downloads are never removed. Live (HLS) streams can't be cached, and nothing is cached on Data Saver cellular quality."
        ) {
            Toggle("Cache Played Songs", isOn: Binding(get: { settings.playCacheEnabled }, set: { settings.playCacheEnabled = $0 })).waveToggle()
            if settings.playCacheEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Size Limit")
                        Spacer()
                        Text(Int64(settings.playCacheCapMB) * 1_000_000, format: .byteCount(style: .file))
                            .foregroundStyle(Color.waveSecondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(settings.playCacheCapMB) },
                            set: { settings.playCacheCapMB = Int($0) }
                        ),
                        in: 256...10240, step: 256
                    )
                    .onChange(of: settings.playCacheCapMB) { services.playCache.prune() }
                }
            }
            ValueRow(title: "Cached Songs") {
                Text("\(services.playCache.count.formatted()) · \(services.playCache.totalBytes.formatted(.byteCount(style: .file)))")
                    .foregroundStyle(Color.waveSecondary)
            }
            if services.playCache.count > 0 {
                Button("Clear Play Cache", role: .destructive) { services.playCache.clear() }
            }
        }
        BackupGroup()
    }

    @ViewBuilder
    private func appearance(settings: AppSettings) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Theme")
            WaveSegments(options: AppearanceMode.allCases, selection: Binding(get: { settings.appearance }, set: { settings.appearance = $0 })) { $0.rawValue.capitalized }
        }
        ConnectedGroup(title: "Accent", footer: "Accent colours are curated per icon colour. Turn off the link to pick an accent independently of the app icon.") {
            Toggle("Link Accent to App Icon", isOn: Binding(get: { settings.iconThemeLinked }, set: { settings.iconThemeLinked = $0 })).waveToggle()
            if !settings.iconThemeLinked {
                ValueRow(title: "Accent Colour") {
                    Menu {
                        Picker("Accent Colour", selection: Binding(
                            get: { AccentTheme.current },
                            set: { UserDefaults.standard.set($0.rawValue, forKey: AccentTheme.defaultsKey) }
                        )) {
                            ForEach(AccentTheme.allCases) { Text($0.title).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(AccentTheme.current.title)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                        .foregroundStyle(Color.waveSecondary)
                    }
                }
            }
            ValueRow(title: "Accent Intensity") {
                Menu {
                    Picker("Accent Intensity", selection: Binding(get: { settings.accentIntensity }, set: { settings.accentIntensity = $0 })) {
                        ForEach(AccentIntensity.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(settings.accentIntensity.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Color.waveSecondary)
                }
            }
        }
        ConnectedGroup(title: "Player", footer: "Cover Motion drifts the artwork slowly when no real Canvas loop exists.") {
            ValueRow(title: "Player Background") {
                Menu {
                    Picker("Player Background", selection: Binding(get: { settings.playerBackground }, set: { settings.playerBackground = $0 })) {
                        ForEach(PlayerBackground.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(settings.playerBackground.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Color.waveSecondary)
                }
            }
            Toggle("Moving Covers (Canvas)", isOn: Binding(get: { settings.showsCanvas }, set: { settings.showsCanvas = $0 })).waveToggle()
            Toggle("Cover Motion Without Canvas", isOn: Binding(get: { settings.canvasMotion }, set: { settings.canvasMotion = $0 })).waveToggle()
        }
        ConnectedGroup(title: "Layout", footer: "Tab labels apply to the in-app dock; the system tab bar keeps its own labels.") {
            ValueRow(title: "Artwork Corners") {
                Menu {
                    Picker("Artwork Corners", selection: Binding(get: { settings.artworkCorner }, set: { settings.artworkCorner = $0 })) {
                        ForEach(ArtworkCorner.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(settings.artworkCorner.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Color.waveSecondary)
                }
            }
            ValueRow(title: "Tab Bar Labels") {
                Menu {
                    Picker("Tab Bar Labels", selection: Binding(get: { settings.tabBarLabels }, set: { settings.tabBarLabels = $0 })) {
                        ForEach(TabBarLabels.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(settings.tabBarLabels.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Color.waveSecondary)
                }
            }
            Toggle("Reduce Transparency", isOn: Binding(get: { settings.reduceTransparency }, set: { settings.reduceTransparency = $0 })).waveToggle()
        }
        AppIconPicker()
    }

    @ViewBuilder
    private var integrations: some View {
        ConnectedGroup(title: "Jam", footer: "Listen to the same songs with others at the same time.") {
            RouteRow(title: "Room", value: services.jam.room.map { $0.name.isEmpty ? $0.code : $0.name } ?? "None", route: .jam)
        }
        ConnectedGroup(title: "Accounts", footer: "Playlists and liked songs from YouTube Music and Spotify.") {
            RouteRow(title: "Connected", value: connectedAccounts, route: .accounts)
        }
        ConnectedGroup(title: "Addons", footer: "Addons find songs in other places, often in better quality.") {
            RouteRow(title: "Installed", value: services.addons.addons.count.formatted(), route: .addons)
        }
        ConnectedGroup(title: "Scrobbling", footer: "Sends what you play to your listening profile.") {
            RouteRow(title: "Connected", value: connectedServices, route: .scrobbling)
        }
        ConnectedGroup(title: "Open Links", footer: "Open a YouTube link in LastWave with lastwave://open?url=<link>, or search with lastwave://search?q=<words>.") {
            ValueRow(title: "Link Scheme") {
                Text("lastwave://").foregroundStyle(Color.waveSecondary)
            }
        }
    }

    private var connectedServices: String { list(services.scrobbler.accounts.map(\.service.title)) }
    private var connectedAccounts: String { list(services.accounts.accounts.map(\.service.title)) }

    private func list(_ names: [String]) -> String {
        names.isEmpty ? "None" : names.formatted(.list(type: .and, width: .narrow))
    }

    private func equalizerSummary(_ equalizer: EqualizerSettings) -> String {
        equalizer.isEnabled ? EqualizerPreset.matching(equalizer.gains)?.name ?? "Custom" : "Off"
    }
}

/// Label + 0...1 slider + percent, used for Vocal Cut and Stereo Width.
struct SliderRow: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer(minLength: 0)
                Text(value, format: .percent.precision(.fractionLength(0)))
                    .foregroundStyle(Color.waveSecondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: 0...1)
                .tint(Color.waveAccent)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 4)
    }
}

struct RouteRow: View {
    let title: String
    let value: String
    let route: Route
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button { navigator.open(route) } label: {
            ValueRow(title: title) {
                HStack(spacing: 8) {
                    Text(value)
                    Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true)
                }
                .foregroundStyle(Color.waveSecondary)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct QualityRow: View {
    let title: String
    @Binding var quality: AudioQuality

    var body: some View {
        ValueRow(title: title) {
            Menu {
                Picker(title, selection: $quality) {
                    ForEach(AudioQuality.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(quality.title)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .waveChip()
            }
            .accessibilityLabel(title)
            .accessibilityValue(quality.title)
        }
    }
}
