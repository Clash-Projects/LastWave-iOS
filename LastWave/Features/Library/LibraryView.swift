import SwiftUI

struct LibraryView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let library = services.library
        List {
            Text("Library")
                .waveFont(.display)
                .accessibilityAddTraits(.isHeader)
                .padding(.vertical, 12)
                .openRow()
            tiles(library)
                .buttonStyle(.plain)
                .openRow()

            ListHeading("Playlists")
            NewPlaylistButton { name in
                navigator.open(.userPlaylist(library.createPlaylist(named: name, tracks: []).id))
            }
            .cardRow(index: 0, count: library.playlists.count + 2)
            Button { navigator.open(.importing) } label: { NewPlaylistLabel(title: "Import Playlist", symbol: "square.and.arrow.down") }
                .buttonStyle(.plain)
                .cardRow(index: 1, count: library.playlists.count + 2)
            ForEach(Array(library.playlists.enumerated()), id: \.element.id) { index, playlist in
                LibraryPlaylistRow(playlist: playlist)
                    .cardRow(index: index + 2, count: library.playlists.count + 2)
            }

            if !library.savedAlbums.isEmpty {
                ListHeading("Recently Added")
                AlbumGrid(albums: Array(library.savedAlbums.prefix(sizeClass == .regular ? 8 : 6))) { _ in }
                    .openRow()
            }
        }
        .waveList()
        .wavePage()
        .navigationTitle("Library")
        .toolbar(.hidden, for: .navigationBar)
    }

    private func tiles(_ library: any LibraryStoring) -> some View {
        let columns = typeSize.isAccessibilitySize ? 1 : sizeClass == .regular ? 4 : 2
        let downloaded = DownloadGroups(services.downloads.items).finished.count
        return VStack(spacing: 12) {
            likedTile(library.liked)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
                tile("Albums", symbol: "square.stack.fill", count: library.savedAlbums.count, to: .savedAlbums)
                tile("Artists", symbol: "music.microphone", count: library.savedArtists.count, to: .savedArtists)
                tile("Podcasts", symbol: "mic.fill", count: services.podcastStore.followed.count, to: .podcasts)
                tile("Downloads", symbol: "arrow.down", count: downloaded, to: .downloads)
                tile("History", symbol: "clock.fill", count: library.history.count, to: .history)
            }
        }
    }

    private func likedTile(_ liked: [Track]) -> some View {
        Button { navigator.open(.likedSongs) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    TileSymbol(name: "heart.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Liked Songs").waveFont(.title)
                        Text(songCount(liked.count)).font(.subheadline).foregroundStyle(Color.waveSecondary)
                    }
                }
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: -32) {
                        ForEach(Array(liked.prefix(3).enumerated()), id: \.element.id) { index, track in
                            Artwork(url: track.artworkURL, side: 72)
                                .shadow(color: .black.opacity(0.2), radius: 6)
                                .zIndex(Double(-index))
                        }
                    }
                }
            }
            .waveCard(padding: 16)
            .contentShape(.rect)
        }
    }

    private func tile(_ title: String, symbol: String, count: Int, to route: Route) -> some View {
        Button { navigator.open(route) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TileSymbol(name: symbol)
                    Spacer(minLength: 0)
                    Text(count, format: .number).waveFont(.number)
                }
                Text(title).waveFont(.section)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .waveCard(padding: 16)
            .contentShape(.rect)
        }
        .accessibilityLabel(title)
        .accessibilityValue(count.formatted())
    }
}

private struct TileSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.headline)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
            .background(Color.waveControl, in: .rect(cornerRadius: Metrics.artworkRadius(for: Metrics.minTapTarget), style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct LibraryPlaylistRow: View {
    let playlist: UserPlaylist

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var isDeleting = false

    var body: some View {
        Button { navigator.open(.userPlaylist(playlist.id)) } label: { PlaylistRow(playlist: playlist) }
            .buttonStyle(.plain)
            .swipeActions {
                // Not marked destructive: that would slide the row away before the question is answered.
                Button("Delete", systemImage: "trash") { isDeleting = true }.tint(.red)
            }
            .confirmationDialog("Delete “\(playlist.name)”?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete Playlist", role: .destructive) { services.library.deletePlaylist(playlist.id) }
            }
    }
}
