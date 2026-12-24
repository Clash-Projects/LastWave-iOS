import SwiftUI

struct ScrobblingView: View {
    @Environment(AppServices.self) private var services
    @State private var connecting: ScrobbleService?
    @State private var connections = 0

    var body: some View {
        let waiting = services.scrobbler.waitingCount
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gridGap) {
                Text("Every song you play is added to the services you connect.")
                    .font(.subheadline)
                    .foregroundStyle(Color.waveSecondary)
                ForEach(ScrobbleService.allCases) { service in
                    ServiceCard(service: service) { connecting = service }
                }
                if waiting > 0 {
                    Label(
                        waiting == 1 ? "1 play is waiting to be sent." : "\(waiting) plays are waiting to be sent.",
                        systemImage: "clock.arrow.circlepath"
                    )
                    .font(.subheadline)
                    .foregroundStyle(Color.waveSecondary)
                }
                Text("A song counts after half of it or four minutes. Songs of 30 seconds or less never count.")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
            }
            .padding(Metrics.margin)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
        .background(Color.waveBackground)
        .navigationTitle("Scrobbling")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $connecting) { service in
            ConnectView(service: service) { connections += 1 }
        }
        .sensoryFeedback(.success, trigger: connections)
    }
}

private struct ServiceCard: View {
    let service: ScrobbleService
    let connect: () -> Void

    @Environment(AppServices.self) private var services
    @State private var isDisconnecting = false

    var body: some View {
        let account = services.scrobbler.accounts.first { $0.service == service }
        VStack(alignment: .leading, spacing: 16) {
            if let account {
                let isEnabled = Binding { account.isEnabled } set: { services.scrobbler.setEnabled(service, $0) }
                Toggle(isOn: isEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(service.title).waveFont(.section)
                        Text(account.username).font(.subheadline).foregroundStyle(Color.waveSecondary)
                    }
                }
                .waveToggle()
                if let problem = account.problem {
                    Label {
                        Text(problem)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                    }
                    .font(.subheadline)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actions(for: account) }
                    VStack(alignment: .leading, spacing: 8) { actions(for: account) }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    WaveSectionTitle(service.title)
                    Text(service.pitch).font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                Button("Connect", action: connect)
                    .prominentAction()
                    .accessibilityLabel("Connect \(service.title)")
            }
        }
        .waveCard()
        .confirmationDialog("Disconnect \(service.title)?", isPresented: $isDisconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { services.scrobbler.disconnect(service) }
        } message: {
            Text("Plays that still wait to be sent are lost. What \(service.title) already has stays there.")
        }
    }

    @ViewBuilder
    private func actions(for account: ScrobbleAccount) -> some View {
        if account.problem != nil {
            Button("Reconnect", action: connect).prominentAction().accessibilityLabel("Reconnect \(service.title)")
        }
        Button("Disconnect") { isDisconnecting = true }.secondaryAction().accessibilityLabel("Disconnect \(service.title)")
    }
}

private extension ScrobbleService {
    var pitch: String {
        switch self {
        case .lastFM: "Keeps your listening history and charts. Needs a free API key of your own."
        case .listenBrainz: "An open listening history by the people behind MusicBrainz."
        }
    }

    /// Where the user finds what has to be pasted.
    var keyPage: URL? {
        switch self {
        case .lastFM: URL(string: "https://www.last.fm/api/account/create")
        case .listenBrainz: URL(string: "https://listenbrainz.org/settings/")
        }
    }
}

private struct ConnectView: View {
    let service: ScrobbleService
    let onConnected: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// The API key or the ListenBrainz token.
    @State private var key = ""
    @State private var secret = ""
    /// Set once Last.fm waits for the user's permission.
    @State private var approvalPage: URL?
    @State private var hasLeft = false
    @State private var problem: String?
    @State private var work: Task<Void, Never>?

    private var isReady: Bool { !key.isEmpty && (service == .listenBrainz || !secret.isEmpty) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.gridGap) {
                    if let approvalPage {
                        permission(approvalPage)
                    } else {
                        keys
                    }
                    if let problem {
                        Label {
                            Text(problem)
                        } icon: {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                        }
                        .font(.subheadline)
                    }
                }
                .padding(Metrics.margin)
                .disabled(work != nil)
            }
            .background(Color.waveBackground)
            .navigationTitle("Connect \(service.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if work != nil {
                    ToolbarItem(placement: .confirmationAction) { ProgressView() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: scenePhase) {
            if scenePhase == .background { hasLeft = true }
            // Back from Last.fm, most likely with permission.
            if scenePhase == .active, hasLeft, approvalPage != nil {
                hasLeft = false
                finish()
            }
        }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder
    private var keys: some View {
        Text(service == .lastFM
            ? "Create an API account on Last.fm. Any name will do, and the callback address can stay empty. Then paste the two codes here."
            : "Copy your user token from the ListenBrainz settings and paste it here.")
            .font(.subheadline)
            .foregroundStyle(Color.waveSecondary)
        if let page = service.keyPage {
            Link(service == .lastFM ? "Get an API Key" : "Get Your Token", destination: page).secondaryAction()
        }
        VStack(spacing: Metrics.connectedGap) {
            let count = service == .lastFM ? 2 : 1
            field(service == .lastFM ? "API Key" : "User Token", $key).connectedRow(index: 0, count: count)
            if service == .lastFM { field("Shared Secret", $secret).connectedRow(index: 1, count: count) }
        }
        Button(service == .lastFM ? "Continue" : "Connect", action: start)
            .buttonStyle(WavePillStyle(fillsWidth: true))
            .disabled(!isReady)
    }

    @ViewBuilder
    private func permission(_ page: URL) -> some View {
        Text("Allow LastWave on the Last.fm page, then come back here.").font(.subheadline).foregroundStyle(Color.waveSecondary)
        Button("I've Allowed It", action: finish).buttonStyle(WavePillStyle(fillsWidth: true))
        Button("Open Last.fm Again") { openURL(page) }.buttonStyle(WavePillStyle(isProminent: false, fillsWidth: true))
    }

    /// Hidden while typing and never filled in again, since these codes give access to the account.
    private func field(_ title: String, _ text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 20)
            .frame(minHeight: 56)
    }

    private func start() {
        run {
            switch service {
            case .lastFM:
                let page = try await services.scrobbler.startLastFM(apiKey: key, secret: secret)
                if Task.isCancelled { return }
                approvalPage = page
                openURL(page)
            case .listenBrainz:
                try await services.scrobbler.connectListenBrainz(token: key)
                close()
            }
        }
    }

    private func finish() {
        run {
            try await services.scrobbler.finishLastFM()
            close()
        }
    }

    private func close() {
        onConnected()
        dismiss()
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        problem = nil
        work = Task {
            do {
                try await action()
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            work = nil
        }
    }
}
