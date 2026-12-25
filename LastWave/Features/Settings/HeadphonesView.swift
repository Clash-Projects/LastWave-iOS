import AVFoundation
import SwiftUI

/// Picks the correction for the headphones that are connected.
struct HeadphonesView: View {
    @Environment(AppServices.self) private var services
    @State private var output = SystemControls.headphones
    @State private var query = ""
    @State private var models: [HeadphoneModel] = []
    @State private var isSearching = false
    @State private var problem: String?
    /// The one whose profile is being fetched.
    @State private var chosen: HeadphoneModel?

    var body: some View {
        WaveScrollPage {
            if let output {
                current(output)
                search(output)
            } else {
                ContentUnavailableView(
                    "No Headphones", systemImage: "headphones",
                    description: Text("Connect your headphones to choose a profile for them. It comes back whenever you connect them again.")
                )
            }
        }
        .navigationTitle("Headphones")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
            output = SystemControls.headphones
        }
        .task(id: query) { await find() }
        .task(id: chosen) { await fetch() }
    }

    private func current(_ output: String) -> some View {
        ConnectedGroup(title: output, footer: "Measurements by the AutoEq project. Works along with the equalizer, but not with Dolby Atmos.") {
            if let profile = services.settings.headphones[output] {
                HeadphoneRow(model: profile.model) { Image(systemName: "checkmark").fontWeight(.bold).accessibilityLabel("In use") }
                Button("Remove Profile", role: .destructive) { services.settings.headphones[output] = nil }
                    .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
            } else {
                Text("No profile").foregroundStyle(Color.waveSecondary)
            }
        }
    }

    private func search(_ output: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Find a Profile")
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                TextField("Brand and model", text: $query).autocorrectionDisabled().submitLabel(.search)
                if isSearching { ProgressView() }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .connectedRow(index: 0, count: 1)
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
        guard let chosen, let output else { return }
        do {
            let profile = try await services.headphones.profile(of: chosen)
            guard !Task.isCancelled else { return }
            services.settings.headphones[output] = profile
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
