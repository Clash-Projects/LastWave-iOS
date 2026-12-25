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
                Toggle("Normalize Volume", isOn: $settings.normalizeLoudness).waveToggle()
                Toggle("Autoplay", isOn: $settings.autoplay).waveToggle()
            }
            TransitionSettings(settings: settings)
            ConnectedGroup(title: "Downloads") {
                QualityRow(title: "Download Quality", quality: $settings.downloadQuality)
                Toggle("Download over Cellular", isOn: $settings.downloadsOnCellular).waveToggle()
            }
            ConnectedGroup(title: "Player", footer: "Short loops from Spotify when you're signed in there, otherwise from Apple Music.") {
                Toggle("Moving Covers", isOn: $settings.showsCanvas).waveToggle()
            }
            ConnectedGroup(title: "Lyrics", footer: "Romanized lyrics show how lines in other scripts sound." + (LyricsTranslation.isSupported ? " Translations are made on your device." : "")) {
                Toggle("Romanized Lyrics", isOn: $settings.showRomanizedLyrics).waveToggle()
                if LyricsTranslation.isSupported { Toggle("Translated Lyrics", isOn: $settings.translatesLyrics).waveToggle() }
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

private struct TransitionSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Between Songs")
            WaveSegments(options: SongTransition.allCases, selection: $settings.transition) { $0.rawValue.capitalized }
            if settings.transition == .crossfade {
                VStack(alignment: .leading, spacing: 4) {
                    ValueRow(title: "Length") {
                        Text("\(Int(settings.crossfade)) seconds").monospacedDigit().foregroundStyle(Color.waveSecondary)
                    }
                    Slider(value: $settings.crossfade, in: 1...12, step: 1) { Text("Length") }
                        .accessibilityValue("\(Int(settings.crossfade)) seconds")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .connectedRow(index: 0, count: 1)
            }
            Text(note).font(.footnote).foregroundStyle(Color.waveSecondary)
        }
    }

    private var note: String {
        switch settings.transition {
        case .gapless: "Songs follow each other without a pause."
        case .crossfade: "Songs fade into each other, except when you play an album in order."
        case .automix: "Listens ahead and mixes songs like a DJ, on the beat where they match. Albums in order stay as they are."
        }
    }
}

struct RouteRow: View {
    let title: String
    let value: String
    let route: Route
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button { navigator.open(route) } label: {
            ValueRow(title: title) { Text(value).foregroundStyle(Color.waveSecondary) }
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
