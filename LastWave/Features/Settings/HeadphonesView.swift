import AVFoundation
import SwiftUI

/// Picks the correction for the headphones that are connected.
struct HeadphonesView: View {
    @Environment(AppServices.self) private var services
    @State private var output = SystemControls.headphones
    @State private var query = ""
    @FocusState private var isFocused: Bool
    @State private var models: [HeadphoneModel] = []
    @State private var isSearching = false
    @State private var problem: String?
    /// The one whose profile is being fetched.
    @State private var chosen: HeadphoneModel?
    /// Route name of the saved profile being renamed.
    @State private var renaming: String?
    @State private var renameText = ""

    var body: some View {
        WaveScrollPage {
            if let output {
                current(output)
                soundProfile(output)
            } else {
                ContentUnavailableView(
                    "No Headphones", systemImage: "headphones",
                    description: Text("Connect your headphones to save a profile for them. You can still search AutoEQ below and load a profile into the Parametric EQ.")
                )
            }
            search(output)
            savedProfiles
        }
        .navigationTitle("Headphones")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
            output = SystemControls.headphones
        }
        .task(id: query) { await find() }
        .task(id: chosen) { await fetch() }
        .alert("Rename Profile", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let renaming, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    services.settings.headphoneSoundProfiles[renaming]?.displayName = renameText
                }
                renaming = nil
            }
        }
    }

    private func current(_ output: String) -> some View {
        ConnectedGroup(title: output, footer: "Measurements by the AutoEq project. Works along with the equalizer, but not with Dolby Atmos.") {
            if let profile = services.settings.headphones[output] {
                HeadphoneRow(model: profile.model) { Image(systemName: "checkmark").fontWeight(.bold).accessibilityLabel("In use") }
                Button("Load into Parametric EQ") {
                    services.settings.parametricFilters = Array(profile.filters.prefix(10))
                    services.settings.parametricPreamp = min(max(profile.preamp, -12), 12)
                    services.settings.parametricEnabled = true
                    services.settings.headphones[output] = nil
                }
                .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
                Button("Remove Profile", role: .destructive) { services.settings.headphones[output] = nil }
                    .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
            } else {
                Text("No profile").foregroundStyle(Color.waveSecondary)
            }
        }
    }

    /// Equalizer and volume remembered for the connected headphones.
    private func soundProfile(_ output: String) -> some View {
        let settings = services.settings
        return ConnectedGroup(title: "Sound Profile", footer: "Saves the current equalizer and volume for these headphones. With auto-apply on, both come back whenever they connect.") {
            if let profile = settings.headphoneSoundProfiles[output] {
                HStack(spacing: 12) {
                    Image(systemName: "headphones").foregroundStyle(Color.waveAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.displayName)
                        Text("\(presetName(profile.equalizer)) · Volume \(Int((profile.volume * 100).rounded()))%")
                            .font(.footnote).foregroundStyle(Color.waveSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(Color.waveAccent)
                        .accessibilityLabel("Saved for connected headphones")
                }
            }
            Button(settings.headphoneSoundProfiles[output] == nil ? "Save Current EQ and Volume" : "Update with Current EQ and Volume") {
                let existing = settings.headphoneSoundProfiles[output]
                settings.headphoneSoundProfiles[output] = DeviceSoundProfile(
                    displayName: existing?.displayName ?? output,
                    equalizer: settings.equalizer,
                    volume: HeadphoneProfiles.currentVolume
                )
            }
            .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
            Toggle("Auto-apply on Connect", isOn: Binding(
                get: { settings.headphoneAutoApply },
                set: { settings.headphoneAutoApply = $0 }
            )).waveToggle()
        }
    }

    private var savedProfiles: some View {
        let profiles = services.settings.headphoneSoundProfiles
        return Group {
            if !profiles.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    WaveSectionTitle("Saved Profiles")
                    ConnectedGroup {
                        ForEach(profiles.keys.sorted(), id: \.self) { route in
                            if let profile = profiles[route] {
                                HStack(spacing: 12) {
                                    Image(systemName: route == output ? "headphones" : "headphones.slash")
                                        .foregroundStyle(route == output ? Color.waveAccent : Color.waveSecondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.displayName)
                                        Text("\(route) · \(presetName(profile.equalizer)) · Volume \(Int((profile.volume * 100).rounded()))%")
                                            .font(.footnote).foregroundStyle(Color.waveSecondary)
                                    }
                                    Spacer(minLength: 0)
                                    Menu {
                                        Button("Apply Now", systemImage: "play.circle") {
                                            HeadphoneProfiles.apply(profile, to: services.settings)
                                        }
                                        Button("Rename", systemImage: "pencil") {
                                            renameText = profile.displayName
                                            renaming = route
                                        }
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            services.settings.headphoneSoundProfiles[route] = nil
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                            .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                                    }
                                    .accessibilityLabel("Options for \(profile.displayName)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func presetName(_ equalizer: EqualizerSettings) -> String {
        guard equalizer.isEnabled else { return "EQ off" }
        return EqualizerPreset.matching(equalizer.gains)?.name ?? "Custom EQ"
    }

    private func search(_ output: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Find a Profile")
            WaveSearchField(hint: "Brand and model", text: $query, isFocused: $isFocused, isBusy: isSearching)
            if let problem { ProblemLabel(problem) }
            ConnectedGroup {
                ForEach(models) { model in
                    Button { chosen = model } label: {
                        HeadphoneRow(model: model) { if chosen == model { ProgressView() } }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .disabled(chosen != nil)
        }
    }

    private func find() async {
        problem = nil
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            models = []
            isSearching = false
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        isSearching = true
        do {
            let found = try await services.headphones.models(matching: query)
            guard !Task.isCancelled else { return }
            models = found
            if found.isEmpty { problem = "Nobody has measured headphones with this name." }
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        isSearching = false
    }

    private func fetch() async {
        guard let chosen else { return }
        do {
            let profile = try await services.headphones.profile(of: chosen)
            guard !Task.isCancelled else { return }
            if let output {
                // Connected: the profile applies to these headphones. It is
                // NOT also copied into Parametric EQ, or it would correct twice.
                services.settings.headphones[output] = profile
            } else {
                // Nothing connected: load it into the Parametric EQ (first
                // 10 filters) so it still applies and can be fine-tuned.
                services.settings.parametricFilters = Array(profile.filters.prefix(10))
                services.settings.parametricPreamp = min(max(profile.preamp, -12), 12)
                services.settings.parametricEnabled = true
            }
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        self.chosen = nil
    }
}

private struct HeadphoneRow<Trailing: View>: View {
    let model: HeadphoneModel
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                Text(model.source).font(.footnote).foregroundStyle(Color.waveSecondary)
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}
