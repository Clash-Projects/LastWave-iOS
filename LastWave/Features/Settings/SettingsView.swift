import SwiftUI

struct SettingsView: View {
    private static let source = URL(string: "https://github.com/Clash-Projects/LastWave-iOS")
    private static let license = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")

    @Environment(AppServices.self) private var services

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode == .system ? "Automatic" : mode.rawValue.capitalized).tag(mode)
                    }
                }
            }
            Section {
                qualityPicker("Wi-Fi Streaming", $settings.wifiQuality)
                qualityPicker("Cellular Streaming", $settings.cellularQuality)
                NavigationLink(value: Route.equalizer) {
                    LabeledContent("Equalizer", value: equalizerSummary(settings.equalizer))
                }
                Toggle("Normalize Volume", isOn: $settings.normalizeLoudness)
                Toggle("Autoplay", isOn: $settings.autoplay)
            } header: {
                Text("Audio")
            } footer: {
                Text("Lossless and higher use much more data. Autoplay continues with similar songs when the queue ends.")
            }
            Section("Downloads") {
                qualityPicker("Download Quality", $settings.downloadQuality)
                Toggle("Download over Cellular", isOn: $settings.downloadsOnCellular)
            }
            Section {
                Toggle("Romanized Lyrics", isOn: $settings.showRomanizedLyrics)
            } header: {
                Text("Lyrics")
            } footer: {
                Text("Shows how lines in other scripts sound, in Latin letters.")
            }
            Section {
                NavigationLink(value: Route.addons) {
                    LabeledContent("Addons", value: services.addons.addons.count, format: .number)
                }
            } footer: {
                Text("Addons find songs in other places, often in better quality.")
            }
            Section {
                Toggle("Live Activities", isOn: $settings.liveActivities)
            } footer: {
                Text("Shows the current song on the Lock Screen and in the Dynamic Island.")
            }
            Section {
                LabeledContent("Version", value: version)
                if let source = Self.source { Link("Source Code", destination: source) }
                if let license = Self.license { Link("License", destination: license) }
            } header: {
                Text("About")
            } footer: {
                Text("LastWave is free software under the GNU General Public License, version 3. It comes with no warranty.")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private func qualityPicker(_ title: String, _ selection: Binding<AudioQuality>) -> some View {
        Picker(title, selection: selection) {
            ForEach(AudioQuality.allCases) { Text($0.title).tag($0) }
        }
    }

    private func equalizerSummary(_ equalizer: EqualizerSettings) -> String {
        equalizer.isEnabled ? EqualizerPreset.matching(equalizer.gains)?.name ?? "Custom" : "Off"
    }
}
