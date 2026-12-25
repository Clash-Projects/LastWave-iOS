import SwiftUI
import UniformTypeIdentifiers

/// Brings a playlist in from a link, a file or an account.
struct ImportView: View {
    private static let fileTypes: [UTType] =
        [.commaSeparatedText, .tabSeparatedText, .plainText, .m3uPlaylist] + [UTType(filenameExtension: "m3u8")].compactMap(\.self)

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var link = ""
    @State private var isChoosingFile = false

    var body: some View {
        let importer = services.importer
        WaveScrollPage {
            if importer.state != .idle { ImportStateCard(state: importer.state) }
            Group {
                VStack(alignment: .leading, spacing: 12) {
                    WaveSectionTitle("From a Link")
                    HStack(spacing: 12) {
                        TextField("Playlist Link", text: $link, prompt: .hint("https://"))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit(importLink)
                        PasteButton(payloadType: String.self) { @Sendable strings in
                            Task { @MainActor in link = strings.first ?? link }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        // The system draws its label white, which the light accent of dark mode would hide.
                        .tint(Color(.darkGray))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 60)
                    .connectedRow(index: 0, count: 1)
                    Text("Public playlists on Spotify, Apple Music and YouTube.").font(.footnote).foregroundStyle(Color.waveSecondary)
                    Button("Import", action: importLink)
                        .prominentAction()
                        .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ConnectedGroup(title: "From a File", footer: "CSV and M3U playlists, or a text file with one “Artist - Title” per line.") {
                    Button { isChoosingFile = true } label: { row("Choose File", symbol: "folder.fill") }.buttonStyle(.plain)
                }
                ConnectedGroup(title: "From an Account") {
                    ForEach(MusicService.allCases) { service in
                        let account = services.accounts.account(for: service)
                        Button { navigator.open(account == nil ? .accounts : .accountPlaylists(service)) } label: {
                            ValueRow(title: service.title) { Text(account?.name ?? "Sign In").foregroundStyle(Color.waveSecondary) }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .disabled(importer.state.isRunning)
        }
        .navigationTitle("Import Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: Self.fileTypes) { result in
            if case .success(let file) = result { importer.start(.file(file)) }
        }
    }

    private func row(_ title: String, symbol: String) -> some View {
        ValueRow(title: title) { Image(systemName: symbol).foregroundStyle(Color.waveSecondary).accessibilityHidden(true) }
    }

    private func importLink() {
        services.importer.start(.link(link))
        link = ""
    }
}

private struct ImportStateCard: View {
    let state: ImportState

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch state {
            case .idle: EmptyView()
            case .reading:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Reading the playlist")
                }
                Button("Cancel") { services.importer.reset() }.secondaryAction()
            case .matching(let title, let done, let total):
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).waveFont(.section)
                    ProgressView(value: Double(done), total: Double(max(total, 1))).tint(Color.waveAccent)
                    Text("\(done) of \(total) songs").font(.subheadline).monospacedDigit().foregroundStyle(Color.waveSecondary)
                }
                Button("Cancel") { services.importer.reset() }.secondaryAction()
            case .finished(let result): finished(result)
            case .failed(let problem):
                ProblemLabel(problem)
                Button("OK") { services.importer.reset() }.secondaryAction()
            }
        }
        .waveCard()
    }

    @ViewBuilder
    private func finished(_ result: ImportResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(result.title).waveFont(.section)
            Text("\(songCount(result.found)) imported").font(.subheadline).foregroundStyle(Color.waveSecondary)
            if result.isCutShort {
                Text("The public page only lists the first songs. Sign in to the service to import all of them.")
                    .font(.subheadline)
                    .foregroundStyle(Color.waveSecondary)
            }
        }
        if !result.missing.isEmpty {
            DisclosureGroup("\(songCount(result.missing.count)) not found") {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(result.missing.enumerated()), id: \.offset) { Text($1) }
                }
                .font(.subheadline)
                .foregroundStyle(Color.waveSecondary)
                .padding(.top, 8)
            }
            .tint(.primary)
        }
        HStack(spacing: 8) {
            Button("Open") {
                navigator.open(result.playlistID.map(Route.userPlaylist) ?? .likedSongs)
                services.importer.reset()
            }
            .prominentAction()
            Button("Done") { services.importer.reset() }.secondaryAction()
        }
    }
}

/// What an account holds. Tapping a playlist imports it.
struct AccountPlaylistsView: View {
    let service: MusicService

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let accounts = services.accounts
        LoadingView { @MainActor in
            try await accounts.playlists(of: service)
        } content: { playlists in
            WaveScrollPage {
                ConnectedGroup(footer: "Tap a playlist to import it.") {
                    row("Liked Songs", source: .likedSongs(service)) {
                        Image(systemName: "heart.fill")
                            .frame(width: Metrics.rowArtwork, height: Metrics.rowArtwork)
                            .background(
                                Color.waveControl, in: .rect(cornerRadius: Metrics.artworkRadius(for: Metrics.rowArtwork), style: .continuous)
                            )
                    }
                    ForEach(playlists) { playlist in
                        row(playlist.title, subtitle: playlist.subtitle, source: .playlist(service, id: playlist.id, title: playlist.title)) {
                            Artwork(url: playlist.artworkURL, side: Metrics.rowArtwork)
                        }
                    }
                }
            }
        }
        .wavePage()
        .navigationTitle(service.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, subtitle: String? = nil, source: ImportSource, @ViewBuilder cover: () -> some View) -> some View {
        Button {
            services.importer.reset()
            services.importer.start(source)
            navigator.showImport()
        } label: {
            HStack(spacing: 12) {
                cover().accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(2)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                Image(systemName: "square.and.arrow.down").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(services.importer.state.isRunning)
        .accessibilityHint("Imports it")
    }
}
