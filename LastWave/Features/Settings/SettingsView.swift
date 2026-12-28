import SwiftUI

struct SettingsView: View {
    private static let source = URL(string: "https://github.com/Clash-Projects/LastWave-iOS")
    private static let license = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")
    private static let fontLicense = URL(string: "https://openfontlicense.org")

    @Environment(AppServices.self) private var services

    var body: some View {
        @Bindable var settings = services.settings
        WaveScrollPage {
            ProfileCard()
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Appearance")
                WaveSegments(options: AppearanceMode.allCases, selection: $settings.appearance) { $0.rawValue.capitalized }
            }
            ConnectedGroup(
                title: "Audio",
                footer: "Lossless and higher use much more data. Autoplay continues with similar songs when the queue ends."
            ) {
                QualityRow(title: "Wi-Fi Streaming", quality: $settings.wifiQuality)
                QualityRow(title: "Cellular Streaming", quality: $settings.cellularQuality)
                RouteRow(title: "Equalizer", value: equalizerSummary(settings.equalizer), route: .equalizer)
                RouteRow(title: "Headphones", value: settings.headphones.isEmpty ? "None" : settings.headphones.count.formatted(), route: .headphones)
                RouteRow(title: "Between Songs", value: settings.transition.rawValue.capitalized, route: .mixing)
                Toggle("Normalize Volume", isOn: $settings.normalizeLoudness).waveToggle()
                Toggle("Autoplay", isOn: $settings.autoplay).waveToggle()
            }
            ConnectedGroup(
                title: "Downloads",
                footer: "Smart Cache keeps your most played songs downloaded for offline listening, removing the oldest downloads past the size limit."
            ) {
                QualityRow(title: "Download Quality", quality: $settings.downloadQuality)
                Toggle("Download over Cellular", isOn: $settings.downloadsOnCellular).waveToggle()
                Toggle("Smart Cache", isOn: $settings.smartCacheEnabled).waveToggle()
                if settings.smartCacheEnabled {
                    ValueRow(title: "Cache Size Limit") {
                        Menu {
                            Picker("Cache Size Limit", selection: $settings.smartCacheCapMB) {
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
            ConnectedGroup(title: "Player", footer: "Gesture Player: swipe the cover for next or previous, double-tap or pinch it for lyrics, shake to toggle shuffle. Moving covers are short loops from Spotify when you're signed in there, otherwise from Apple Music.") {
                Toggle("Gesture Player", isOn: $settings.gesturePlayer).waveToggle()
                Toggle("Moving Covers", isOn: $settings.showsCanvas).waveToggle()
            }
            ConnectedGroup(title: "Lyrics", footer: LyricsReadingRows.footer) { LyricsReadingRows(settings: settings) }
            ConnectedGroup(title: "Jam", footer: "Listen to the same songs with others at the same time.") {
                RouteRow(title: "Room", value: services.jam.room.map { $0.name.isEmpty ? $0.code : $0.name } ?? "None", route: .jam)
            }
            ConnectedGroup(title: "Accounts", footer: "Playlists and liked songs from YouTube Music and Spotify.") {
                RouteRow(title: "Connected", value: connectedAccounts, route: .accounts)
            }
            BackupGroup()
            ConnectedGroup(title: "Addons", footer: "Addons find songs in other places, often in better quality.") {
                RouteRow(title: "Installed", value: services.addons.addons.count.formatted(), route: .addons)
            }
            ConnectedGroup(title: "Scrobbling", footer: "Sends what you play to your listening profile.") {
                RouteRow(title: "Connected", value: connectedServices, route: .scrobbling)
            }
            ConnectedGroup(title: "Live Activities", footer: "Also in the Dynamic Island, on iPhones that have one.") {
                Toggle("Show on Lock Screen", isOn: $settings.liveActivities).waveToggle()
            }
            AppIconPicker()
            ConnectedGroup(
                title: "About",
                footer: "LastWave is free software under the GNU General Public License, version 3. It comes with no warranty."
            ) {
                ValueRow(title: "Version") { Text(version).foregroundStyle(Color.waveSecondary) }
                if let source = Self.source { LinkRow(title: "Source Code", url: source) }
                if let license = Self.license { LinkRow(title: "License", url: license) }
                if let fontLicense = Self.fontLicense { LinkRow(title: "Google Sans Flex License", url: fontLicense) }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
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

private struct LinkRow: View {
    let title: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            ValueRow(title: title) {
                Image(systemName: "arrow.up.right").font(.footnote.bold()).foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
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
