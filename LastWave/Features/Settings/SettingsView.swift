import SwiftUI

/// Settings in the iOS Settings shape: a large title, the profile card,
/// then grouped inset lists of folders — white outline symbols, standard
/// rows, chevrons, hairlines inset to the label — each folder opening its
/// own subpage of the same grouped lists. Every previous setting lives in
/// exactly one folder.
struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        WaveScrollPage {
            ProfileCard()
            UpdateBanner()
            folderGroup([.playback, .audio])
            folderGroup([.library, .content, .storage])
            folderGroup([.appearance, .miscellaneous, .advanced])
            folderGroup([.integrations, .about])
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
    }
}

extension SettingsView {
    /// One grouped inset list of folders, as iOS Settings groups its rows:
    /// white outline symbol, title with its detail under it, chevron, and a
    /// hairline between rows inset to the title.
    private func folderGroup(_ folders: [SettingsFolder]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(folders.enumerated()), id: \.element) { index, folder in
                if index > 0 {
                    Divider().padding(.leading, 58).opacity(0.6)
                }
                Button { navigator.open(.settingsFolder(folder)) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: folder.symbol)
                            .font(.system(size: 21, weight: .light))
                            .foregroundStyle(Color.primary)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.title)
                                .font(.body)
                                .foregroundStyle(Color.primary)
                            Text(folder.detail)
                                .font(.footnote)
                                .foregroundStyle(Color.waveSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.waveSecondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .liquidGlassCard(radius: 12)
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
            case .content: ContentPreferencesGroup(settings: settings)
            case .storage: StorageGroup(settings: settings)
            case .miscellaneous: MiscellaneousGroup(settings: settings)
            case .advanced: AdvancedGroup(settings: settings)
            case .integrations: integrations
            case .about: AboutSection()
            }
        }
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func playback(settings: AppSettings) -> some View {
        AppleGroup(title: "Player", footer: "Gesture Player: swipe the cover for next or previous, double-tap or pinch it for lyrics, shake to toggle shuffle. Moving covers are short loops from Spotify when you're signed in there, otherwise from Apple Music; without a loop, the cover drifts slowly instead.") {
            Toggle("Gesture Player", isOn: Binding(get: { settings.gesturePlayer }, set: { settings.gesturePlayer = $0 })).waveToggle()
            Toggle("Moving Covers", isOn: Binding(get: { settings.showsCanvas }, set: { settings.showsCanvas = $0 })).waveToggle()
            Toggle("Cover Motion Without Canvas", isOn: Binding(get: { settings.canvasMotion }, set: { settings.canvasMotion = $0 })).waveToggle()
            Toggle("Autoplay", isOn: Binding(get: { settings.autoplay }, set: { settings.autoplay = $0 })).waveToggle()
        }
        AppleGroup(title: "Lyrics", footer: LyricsReadingRows.footer) { LyricsReadingRows(settings: settings) }
        AppleGroup(title: "Live Activities", footer: "Also in the Dynamic Island, on iPhones that have one.") {
            Toggle("Show on Lock Screen", isOn: Binding(get: { settings.liveActivities }, set: { settings.liveActivities = $0 })).waveToggle()
        }
        AppleGroup(title: "Siri & Shortcuts", footer: "Try: Play my liked songs in LastWave, Next song in LastWave, Open my Wrapped in LastWave.") {
            ValueRow(title: "Voice Shortcuts") {
                Image(systemName: "mic.fill").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func audio(settings: AppSettings) -> some View {
        AppleGroup(
            title: "Audio",
            footer: "Normalize Volume brings every song to the same loudness, so quiet and loud tracks sit level; Volume Level picks how loud that shared level is. Lossless and higher use much more data. Vocal Cut lowers centred vocals for karaoke (mid-side, not stem separation); Stereo Width widens the image. Both also live in the player menu."
        ) {
            QualityRow(title: "Wi-Fi Streaming", quality: Binding(get: { settings.wifiQuality }, set: { settings.wifiQuality = $0 }))
            QualityRow(title: "Cellular Streaming", quality: Binding(get: { settings.cellularQuality }, set: { settings.cellularQuality = $0 }))
            ValueRow(title: "Direct Source") {
                Menu {
                    Picker("Direct Source", selection: Binding(get: { settings.directSource }, set: { settings.directSource = $0 })) {
                        ForEach(DirectSourceMode.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(settings.directSource.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Color.waveSecondary)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Direct Source")
                .accessibilityValue(settings.directSource.title)
            }
            Text(settings.directSource.detail)
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
            RouteRow(title: "Equalizer", value: equalizerSummary(settings.equalizer), route: .equalizer)
            RouteRow(title: "Headphones", value: settings.headphones.isEmpty ? "None" : settings.headphones.count.formatted(), route: .headphones)
            RouteRow(title: "Between Songs", value: settings.transition.rawValue.capitalized, route: .mixing)
            Toggle("Normalize Volume", isOn: Binding(get: { settings.normalizeLoudness }, set: { settings.normalizeLoudness = $0 })).waveToggle()
            if settings.normalizeLoudness {
                ValueRow(title: "Volume Level") {
                    Menu {
                        Picker("Volume Level", selection: Binding(get: { settings.loudnessLevel }, set: { settings.loudnessLevel = $0 })) {
                            ForEach(LoudnessLevel.allCases) { Text($0.title).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(settings.loudnessLevel.title)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                        .foregroundStyle(Color.waveSecondary)
                        .contentShape(.rect)
                    }
                    .accessibilityLabel("Volume Level")
                    .accessibilityValue(settings.loudnessLevel.title)
                }
            }
            SliderRow(title: "Vocal Cut (Karaoke)", value: Binding(get: { settings.vocalCut }, set: { settings.vocalCut = $0 }))
            SliderRow(title: "Stereo Width (Spatial)", value: Binding(get: { settings.stereoWidth }, set: { settings.stereoWidth = $0 }))
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Tempo")
                    Spacer()
                    Text("\(settings.tempo.formatted(.number.precision(.fractionLength(2))))×")
                        .foregroundStyle(Color.waveSecondary).monospacedDigit()
                }
                Slider(value: Binding(get: { settings.tempo }, set: { services.player.setRate(Float($0)) }), in: 0.5...2, step: 0.05)
                Text("Speeds up or slows down the song; pitch stays put. Also in the player menu.")
                    .font(.footnote).foregroundStyle(Color.waveSecondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Pitch")
                    Spacer()
                    Text(settings.pitchSemitones == 0 ? "Original" : "\(settings.pitchSemitones > 0 ? "+" : "")\(Int(settings.pitchSemitones)) semitones")
                        .foregroundStyle(Color.waveSecondary).monospacedDigit()
                }
                Slider(value: Binding(get: { settings.pitchSemitones }, set: { settings.pitchSemitones = $0 }), in: -12...12, step: 1)
                if settings.pitchSemitones != 0 {
                    Button("Reset Pitch") { settings.pitchSemitones = 0 }
                }
                Text("Raises or lowers the key without changing tempo. Extreme shifts can sound grainy.")
                    .font(.footnote).foregroundStyle(Color.waveSecondary)
            }
        }
    }

    @ViewBuilder
    private func library(settings: AppSettings) -> some View {
        AppleGroup(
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
        AppleGroup(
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

    @ViewBuilder private func appearance(settings: AppSettings) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("THEME")
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            WaveSegments(options: AppearanceMode.allCases, selection: Binding(get: { settings.appearance }, set: { settings.appearance = $0 })) { $0.rawValue.capitalized }
        }
        AppleGroup(title: "Font", footer: "The font across the app. Rounded is the original LastWave look. Lyrics have their own font in Lyrics Options.") {
            ForEach(WaveFontChoice.allCases) { choice in
                Button {
                    settings.appFont = choice
                } label: {
                    HStack {
                        Text(choice.title).font(choice.font(size: 17, weight: .semibold))
                        Spacer(minLength: 0)
                        Text("LastWave").font(choice.font(size: 17, weight: .semibold)).foregroundStyle(Color.waveSecondary)
                        Image(systemName: "checkmark").fontWeight(.semibold).opacity(settings.appFont == choice ? 1 : 0).accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(settings.appFont == choice ? .isSelected : [])
            }
        }
        ThemePickerGroup(settings: settings)
        AppleGroup(title: "Accent Intensity", footer: "How strong the theme colour reads. The colour itself comes from the theme above — one place, one tap. Long-press your avatar on Home to switch themes from anywhere.") {
            WaveSegments(options: AccentIntensity.allCases, selection: Binding(get: { settings.accentIntensity }, set: { settings.accentIntensity = $0 })) { $0.title }
        }
        AppleGroup(title: "Player", footer: "Frameless is like Canvas: the artwork, or a real Canvas loop when one exists, fills the whole screen edge to edge and the title and controls float directly over it. Hide Status Bar removes the clock, signal and battery icons in the player for true fullscreen. Cover Motion drifts the artwork slowly when no real Canvas loop exists.") {
            Toggle("Frameless Player", isOn: Binding(get: { settings.framelessPlayer }, set: { settings.framelessPlayer = $0 })).waveToggle()
            Toggle("Hide Status Bar in Player", isOn: Binding(get: { settings.hideStatusBarInPlayer }, set: { settings.hideStatusBarInPlayer = $0 })).waveToggle()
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
        AppleGroup(title: "Layout", footer: "Tab labels apply to the in-app dock; the system tab bar keeps its own labels.") {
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
        AppleGroup(title: "Recommendations", footer: services.settings.recommendationsProvider.detail + ". Spotify picks are matched to playable songs here; nothing is played from Spotify itself.") {
            ValueRow(title: "Source") {
                Menu {
                    Picker("Recommendations Source", selection: Binding(get: { services.settings.recommendationsProvider }, set: { services.settings.recommendationsProvider = $0 })) {
                        ForEach(RecommendationProvider.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(services.settings.recommendationsProvider.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Color.waveSecondary)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Recommendations Source")
                .accessibilityValue(services.settings.recommendationsProvider.title)
            }
        }
        AppleGroup(title: "Jam", footer: "Listen to the same songs with others at the same time.") {
            RouteRow(title: "Room", value: services.jam.room.map { $0.name.isEmpty ? $0.code : $0.name } ?? "None", route: .jam)
        }
        AppleGroup(title: "Accounts", footer: "Playlists and liked songs from YouTube Music and Spotify.") {
            RouteRow(title: "Connected", value: connectedAccounts, route: .accounts)
        }
        AppleGroup(title: "Addons", footer: "Addons find songs in other places, often in better quality.") {
            RouteRow(title: "Installed", value: services.addons.addons.count.formatted(), route: .addons)
        }
        AppleGroup(title: "Scrobbling", footer: "Sends what you play to your listening profile.") {
            RouteRow(title: "Connected", value: connectedServices, route: .scrobbling)
        }
        AppleGroup(title: "Open Links", footer: "Open a YouTube link in LastWave with lastwave://open?url=<link>, or search with lastwave://search?q=<words>.") {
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
                HStack(spacing: 6) {
                    Text(value)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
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
                .foregroundStyle(Color.waveSecondary)
                .contentShape(.rect)
            }
            .accessibilityLabel(title)
            .accessibilityValue(quality.title)
        }
    }
}

/// A grouped inset list in the iOS Settings shape: a small uppercase header,
/// one card with a small corner radius, standard rows split by hairlines
/// inset to the label, and a footnote under the card. Each view in
/// `content` becomes one row, as `ConnectedGroup` does elsewhere.
struct AppleGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased())
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                if #available(iOS 18, *) {
                    Group(subviews: content) { rows in
                        ForEach(Array(rows.enumerated()), id: \.element.id) { AppleGroupRow(row: $1, index: $0) }
                    }
                } else {
                    _VariadicView.Tree(AppleGroupRows()) { content }
                }
            }
            .liquidGlassCard(radius: 12)
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
                    .padding(.horizontal, 16)
            }
        }
    }
}

struct AppleGroupRow<Row: View>: View {
    let row: Row
    let index: Int

    var body: some View {
        VStack(spacing: 0) {
            if index > 0 {
                Divider().padding(.leading, 16).opacity(0.6)
            }
            row
                .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }
}

/// `Group(subviews:)` for iOS 17.
struct AppleGroupRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        ForEach(Array(children.enumerated()), id: \.element.id) { AppleGroupRow(row: $1, index: $0) }
    }
}


/// Colour themes, redefined: one horizontal strip of live preview cards.
/// Each card is a miniature of the app in that theme (page, card, accent
/// pill, text lines); one tap applies it instantly to the whole app —
/// including this page, which is the real preview — with a crossfade and
/// a haptic. No link toggles, no separate accent menu to fight it.
private struct ThemePickerGroup: View {
    let settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    @AppStorage(WaveTheme.defaultsKey) private var pickedTheme = ""
    @State private var taps = 0

    private var current: WaveTheme { WaveTheme.current }
    private var followsIcon: Bool { pickedTheme.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("COLOUR THEME")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(followsIcon ? "\(current.title) · from icon" : current.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.waveAccent)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(WaveTheme.allCases) { theme in
                        ThemePreviewCard(theme: theme, scheme: scheme, isCurrent: theme == current) {
                            guard theme != current || followsIcon else { return }
                            taps += 1
                            settings.iconThemeLinked = false
                            withAnimation(.easeInOut(duration: 0.45)) { WaveTheme.apply(theme) }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .scrollTargetBehavior(.viewAligned)
            .sensoryFeedback(.selection, trigger: taps)

            HStack(spacing: 8) {
                Button {
                    taps += 1
                    settings.iconThemeLinked = true
                    withAnimation(.easeInOut(duration: 0.45)) { WaveTheme.followIcon() }
                } label: {
                    Label(followsIcon ? "Matching App Icon" : "Match App Icon",
                          systemImage: followsIcon ? "checkmark.circle.fill" : "app.badge")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Color.waveControl, in: .capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(followsIcon ? Color.waveAccent : Color.primary)
                Text("Tap a card — the whole app changes instantly.")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
            }
            .padding(.horizontal, 16)
        }
    }
}

/// A miniature app screen in one theme: page tint, hero gradient, card,
/// accent pill and text lines, so the choice reads at a glance.
private struct ThemePreviewCard: View {
    let theme: WaveTheme
    let scheme: ColorScheme
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    theme.preview(\.background, scheme: scheme)
                    LinearGradient(
                        colors: [theme.preview(\.accent, scheme: scheme).opacity(scheme == .dark ? 0.55 : 0.38),
                                 theme.preview(\.glassTint, scheme: scheme).opacity(0.7),
                                 .clear],
                        startPoint: .topLeading, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: theme.symbol)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(theme.preview(\.onAccent, scheme: scheme))
                                .frame(width: 22, height: 22)
                                .background(theme.preview(\.accent, scheme: scheme), in: .rect(cornerRadius: 6, style: .continuous))
                            Capsule().fill(Color.primary.opacity(0.75)).frame(width: 34, height: 7)
                            Spacer(minLength: 0)
                            if isCurrent {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(theme.preview(\.accent, scheme: scheme))
                            }
                        }
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.preview(\.card, scheme: scheme))
                            .frame(height: 34)
                            .overlay(alignment: .leading) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Capsule().fill(Color.primary.opacity(0.65)).frame(width: 52, height: 6)
                                    Capsule().fill(Color.primary.opacity(0.35)).frame(width: 36, height: 5)
                                }
                                .padding(.leading, 8)
                            }
                        Capsule()
                            .fill(LinearGradient(colors: [theme.preview(\.accent, scheme: scheme),
                                                          theme.preview(\.gradientEnd, scheme: scheme)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: 56, height: 16)
                            .overlay {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 7, weight: .bold))
                                    .foregroundStyle(theme.preview(\.onAccent, scheme: scheme))
                            }
                    }
                    .padding(10)
                }
                .frame(width: 118, height: 104)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isCurrent ? Color.waveAccent : Color.primary.opacity(0.10),
                                      lineWidth: isCurrent ? 2.5 : 0.5)
                }
                Text(theme.title)
                    .font(.subheadline.weight(isCurrent ? .bold : .medium))
                    .foregroundStyle(isCurrent ? Color.primary : Color.waveSecondary)
                    .padding(.top, 7)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .scaleEffect(isCurrent ? 1 : 0.97)
        .animation(.snappy(duration: 0.3), value: isCurrent)
        .accessibilityLabel("\(theme.title) theme")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
