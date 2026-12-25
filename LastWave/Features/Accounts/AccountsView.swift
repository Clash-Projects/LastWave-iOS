import SwiftUI

struct AccountsView: View {
    private enum Sheet: Identifiable {
        case signIn(MusicService), paste(MusicService), channels
        var id: String { "\(self)" }
    }

    @Environment(AppServices.self) private var services
    @State private var sheet: Sheet?
    @State private var connections = 0

    var body: some View {
        WaveScrollPage {
            VStack(alignment: .leading, spacing: Metrics.gridGap) {
                Text("Bring your playlists and liked songs along. Music plays with or without an account.")
                    .font(.subheadline)
                    .foregroundStyle(Color.waveSecondary)
                ForEach(MusicService.allCases) { service in
                    AccountCard(
                        service: service,
                        signIn: { sheet = .signIn(service) }, paste: { sheet = .paste(service) }, switchChannel: { sheet = .channels }
                    )
                }
                Text("Logins stay in this device's keychain and are only ever sent to the service itself.")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
            }
        }
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .signIn(let service): WebSignInView(service: service) { connections += 1 }
            case .paste(let service): PasteLoginView(service: service) { connections += 1 }
            case .channels: ChannelPicker()
            }
        }
        .sensoryFeedback(.success, trigger: connections)
    }
}

private struct AccountCard: View {
    let service: MusicService
    let signIn: () -> Void
    let paste: () -> Void
    let switchChannel: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var isDisconnecting = false

    var body: some View {
        let account = services.accounts.account(for: service)
        VStack(alignment: .leading, spacing: 16) {
            if let account {
                HStack(spacing: 12) {
                    Artwork(url: account.artworkURL, side: 48, isCircle: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(service.title).waveFont(.section)
                        Text(account.name).font(.subheadline).foregroundStyle(Color.waveSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                if account.isExpired {
                    ProblemLabel("This login has expired. Sign in again to keep using it.")
                } else if service == .youTube {
                    syncOptions
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    WaveSectionTitle(service.title)
                    Text(service.pitch).font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
            }
            let isConnected = account?.isExpired == false
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    mainAction(isConnected: isConnected)
                    otherActions(for: account)
                }
                VStack(spacing: 8) {
                    mainAction(isConnected: isConnected, fillsWidth: true)
                    HStack(spacing: 8) { otherActions(for: account, fillsWidth: true) }.lineLimit(1).minimumScaleFactor(0.8)
                }
                VStack(spacing: 8) {
                    mainAction(isConnected: isConnected, fillsWidth: true)
                    otherActions(for: account, fillsWidth: true)
                }
            }
        }
        .waveCard()
        .confirmationDialog("Disconnect \(service.title)?", isPresented: $isDisconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { services.accounts.disconnect(service) }
        } message: {
            Text("Songs and playlists that are already in LastWave stay here.")
        }
    }

    @ViewBuilder
    private var syncOptions: some View {
        let (sync, history) = (services.sync, services.historySync)
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Sync Likes and Playlists", isOn: Binding { sync.isOn } set: { sync.setOn($0) }).waveToggle()
            Toggle("Sync History", isOn: Binding { history.isOn } set: { history.setOn($0) }).waveToggle()
            Text("Changes go both ways. Playlists you delete in one place stay in the other.")
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
            if let problem = sync.problem ?? history.problem { ProblemLabel(problem) }
            if sync.isOn || history.isOn {
                let isRunning = sync.isRunning || history.isRunning
                HStack {
                    Group {
                        if isRunning {
                            Text("Syncing")
                        } else if let last = sync.isOn ? sync.lastSync : history.lastSync {
                            Text("Synced \(last, format: .relative(presentation: .named))")
                        }
                    }
                    .foregroundStyle(Color.waveSecondary)
                    Spacer()
                    Button("Sync Now") {
                        if sync.isOn { sync.syncNow() }
                        if history.isOn { history.syncNow() }
                    }
                    .fontWeight(.semibold)
                    .frame(minHeight: Metrics.minTapTarget)
                    .disabled(isRunning)
                }
                .font(.footnote)
            }
        }
    }

    private func mainAction(isConnected: Bool, fillsWidth: Bool = false) -> some View {
        Button(isConnected ? "Import" : "Sign In") {
            if isConnected { navigator.open(.accountPlaylists(service)) } else { signIn() }
        }
        .buttonStyle(WavePillStyle(fillsWidth: fillsWidth))
        .accessibilityLabel(isConnected ? "Import from \(service.title)" : "Sign in to \(service.title)")
    }

    private func otherActions(for account: MusicAccount?, fillsWidth: Bool = false) -> some View {
        Group {
            if account?.isExpired != false {
                Button(service == .spotify ? "Paste sp_dc" : "Paste Cookies", action: paste)
            } else if service == .youTube {
                Button("Channel", action: switchChannel).accessibilityLabel("Switch channel")
            }
            if account != nil {
                Button("Disconnect") { isDisconnecting = true }.accessibilityLabel("Disconnect \(service.title)")
            }
        }
        .buttonStyle(WavePillStyle(isProminent: false, fillsWidth: fillsWidth))
    }
}

private extension MusicService {
    var pitch: String {
        switch self {
        case .youTube: "Your own Home page, with likes, playlists and history that stay in sync."
        case .spotify: "Import your playlists and liked songs."
        }
    }

    var pasteHelp: String {
        switch self {
        case .youTube: "Sign in to music.youtube.com in a browser, export its cookies and paste them here. A cookie header, cookies.txt and JSON all work."
        case .spotify: "Sign in to open.spotify.com in a browser and paste the value of its cookie named sp_dc."
        }
    }
}

struct ProblemLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
        .font(.subheadline)
    }
}

private struct PasteLoginView: View {
    let service: MusicService
    let onConnected: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            WaveScrollPage {
                VStack(alignment: .leading, spacing: 12) {
                    Text(service.pasteHelp).font(.subheadline).foregroundStyle(Color.waveSecondary)
                    HStack(spacing: 12) {
                        SecretField(title: service == .spotify ? "sp_dc" : "Cookies", text: $text)
                            .onSubmit(connect)
                        PasteButton(payloadType: String.self) { @Sendable strings in
                            Task { @MainActor in text = strings.first ?? text }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        // The system draws its label white, which the light accent of dark mode would hide.
                        .tint(Color(.darkGray))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 60)
                    .connectedRow(index: 0, count: 1)
                    if let problem { ProblemLabel(problem) }
                }
                Button(action: connect) {
                    if work == nil { Text("Connect") } else { ProgressView().tint(Color.waveOnAccent) }
                }
                .buttonStyle(WavePillStyle(fillsWidth: true))
                .disabled(text.isEmpty)
            }
            .disabled(work != nil)
            .navigationTitle("Connect \(service.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: text) { problem = nil }
        .onDisappear { work?.cancel() }
    }

    private func connect() {
        guard !text.isEmpty, work == nil else { return }
        work = Task {
            do {
                try await services.accounts.connect(service, cookies: text)
                onConnected()
                dismiss()
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            work = nil
        }
    }
}

private struct ChannelPicker: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let accounts = services.accounts
        NavigationStack {
            LoadingView { @MainActor in
                try await accounts.channels()
            } content: { channels in
                WaveScrollPage {
                    ConnectedGroup(footer: services.sync.isOn ? "Switching stops the sync of likes and playlists, so that two libraries don't mix." : nil) {
                        ForEach(channels) { channel in
                            Button {
                                services.accounts.select(channel)
                                dismiss()
                            } label: {
                                row(channel)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(channel.isActive ? .isSelected : [])
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.waveBackground)
            .navigationTitle("Channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ channel: YouTubeChannel) -> some View {
        HStack(spacing: 12) {
            Artwork(url: channel.artworkURL, side: 40, isCircle: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name)
                if let handle = channel.handle { Text(handle).font(.footnote).foregroundStyle(Color.waveSecondary) }
            }
            Spacer(minLength: 0)
            if channel.isActive { Image(systemName: "checkmark").font(.body.bold()).accessibilityHidden(true) }
        }
        .contentShape(.rect)
    }
}
