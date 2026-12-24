import SwiftUI

struct SavedAlbumsView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let albums = services.library.savedAlbums
        Group {
            if albums.isEmpty {
                ContentUnavailableView("No Albums", systemImage: "square.stack", description: Text("Albums you save will appear here."))
            } else {
                ScrollView {
                    AlbumGrid(albums: albums) { album in
                        Button("Remove from Library", systemImage: "trash", role: .destructive) {
                            services.library.setSaved(.album(album), false)
                        }
                    }
                    .padding(.horizontal, Metrics.margin)
                    .padding(.vertical, 12)
                }
            }
        }
        .navigationTitle("Albums")
        .navigationBarTitleDisplayMode(.large)
    }
}

/// Two columns on a phone, as many as fit on a wide screen.
struct AlbumGrid<MenuItems: View>: View {
    let albums: [AlbumSummary]
    @ViewBuilder let menu: (AlbumSummary) -> MenuItems

    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Metrics.gridGap) {
            ForEach(albums) { album in
                Button { navigator.open(.album(album)) } label: { card(album) }
                    .buttonStyle(.plain)
                    .contextMenu { menu(album) }
            }
        }
    }

    private var columns: [GridItem] {
        sizeClass == .regular
            ? [GridItem(.adaptive(minimum: Metrics.cardArtwork), spacing: Metrics.gridGap, alignment: .top)]
            : Array(repeating: GridItem(.flexible(), spacing: Metrics.gridGap, alignment: .top), count: 2)
    }

    private func card(_ album: AlbumSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Artwork(url: album.artworkURL).padding(.bottom, 6)
            HStack(spacing: 4) {
                Text(album.title).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                if album.isExplicit { ExplicitBadge() }
            }
            .font(.subheadline)
            Text(album.artists.map(\.name).formatted(.list(type: .and, width: .narrow)))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(.rect)
    }
}
