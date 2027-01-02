import SwiftUI

/// "Recommended for You" from Spotify, like the desktop app: when Spotify
/// is connected its recommendations lead, resolved to playable YouTube
/// Music tracks; when it is not connected, or gives nothing, this shelf
/// simply does not appear and the YouTube Music shelves below are the
/// fallback. Pinned to YouTube Music in Settings, it never appears.
/// Pinned to Spotify without a login, it offers the sign-in instead.
struct SpotifyShelf: View {
    @Environment(AppServices.self) private var services
    @State private var tracks: [Track] = []

    private var provider: RecommendationProvider { services.settings.recommendationsProvider }
    private var spotify: MusicAccount? {
        services.accounts.account(for: .spotify).flatMap { $0.isExpired ? nil : $0 }
    }
    /// Reloads when the provider or the Spotify login changes.
    private var loadKey: String { "\(provider.rawValue)-\(spotify?.name ?? "none")" }

    var body: some View {
        Group {
            if provider != .youTube {
                if !tracks.isEmpty {
                    ShelfView(shelf: Shelf(
                        id: "spotify-recommended",
                        title: "Recommended for You",
                        subtitle: "From Spotify",
                        style: .songs,
                        items: tracks.map(CatalogItem.track)))
                } else if provider == .spotify, spotify == nil {
                    connectPrompt
                }
            }
        }
        .task(id: loadKey) { await load() }
    }

    private var connectPrompt: some View {
        NavigationLink(value: Route.accounts) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.waveAccent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Recommendations from Spotify").font(.subheadline.weight(.semibold))
                    Text("Connect Spotify and its picks will lead here. YouTube Music fills in until then.")
                        .font(.footnote).foregroundStyle(Color.waveSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.waveSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Metrics.margin)
            .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        tracks = []
        guard provider != .youTube, spotify != nil else { return }
        // Any failure is the fallback working as designed: no shelf,
        // YouTube Music recommendations carry the page.
        guard let songs = try? await services.accounts.spotifyRecommendations(), !songs.isEmpty else { return }
        let finder = SongFinder(catalog: services.catalog)
        var found: [Track] = []
        var seen = Set<Track.ID>()
        // Resolve in small batches so one slow search holds up nothing else.
        for batch in stride(from: 0, to: min(songs.count, 24), by: 6) {
            let slice = Array(songs[batch..<min(batch + 6, songs.count)])
            let resolved = await withTaskGroup(of: (Int, Track?).self) { group in
                for (offset, song) in slice.enumerated() {
                    group.addTask { (offset, try? await finder.find(song.row)) }
                }
                var byOffset: [Int: Track] = [:]
                for await (offset, track) in group { byOffset[offset] = track }
                return slice.indices.compactMap { byOffset[$0] }
            }
            for track in resolved where seen.insert(track.id).inserted { found.append(track) }
            if Task.isCancelled { return }
            if found.count >= 12 { break }
        }
        if !Task.isCancelled { tracks = found }
    }
}
