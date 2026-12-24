import SwiftUI

struct LibraryView: View {
    private static let playlistsHeading = "playlists"

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isPlaylistsHeadingFocused: Bool

    var body: some View {
        ScrollViewReader { scroller in
            List {
                Group {
                    link("Liked Songs", symbol: "heart.fill", to: .likedSongs)
                    Button {
                        withAnimation(reduceMotion ? nil : .smooth) { scroller.scrollTo(Self.playlistsHeading, anchor: .top) }
                        isPlaylistsHeadingFocused = true
                    } label: {
                        HStack {
                            label("Playlists", symbol: "music.note.list")
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    link("Albums", symbol: "square.stack", to: .savedAlbums)
                    link("Artists", symbol: "music.microphone", to: .savedArtists)
                    link("Downloads", symbol: "arrow.down.circle", to: .downloads)
                    link("History", symbol: "clock", to: .history)
                }
                .listRowInsets(.listRow)

                let albums = services.library.savedAlbums
                if !albums.isEmpty {
                    ListHeading("Recently Added")
                    AlbumGrid(albums: Array(albums.prefix(sizeClass == .regular ? 8 : 6))) { _ in }
                        .listRowInsets(.listRow)
                        .listRowSeparator(.hidden)
                }

                ListHeading("Playlists")
                    .id(Self.playlistsHeading)
                    .accessibilityFocused($isPlaylistsHeadingFocused)
                Group {
                    NewPlaylistButton { name in
                        navigator.open(.userPlaylist(services.library.createPlaylist(named: name, tracks: []).id))
                    }
                    ForEach(services.library.playlists) { LibraryPlaylistRow(playlist: $0) }
                }
                .listRowInsets(.listRow)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
        }
        .navigationTitle("Library")
    }

    private func link(_ title: String, symbol: String, to route: Route) -> some View {
        NavigationLink(value: route) { label(title, symbol: symbol) }
    }

    private func label(_ title: String, symbol: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
                .frame(height: 24) // Symbols differ in height; the rows should not.
        }
        .font(.title3)
        .padding(.vertical, 12)
    }
}

private struct LibraryPlaylistRow: View {
    let playlist: UserPlaylist

    @Environment(AppServices.self) private var services
    @State private var isDeleting = false

    var body: some View {
        NavigationLink(value: Route.userPlaylist(playlist.id)) { PlaylistRow(playlist: playlist) }
            .swipeActions {
                // Not marked destructive: that would slide the row away before the question is answered.
                Button("Delete", systemImage: "trash") { isDeleting = true }.tint(.red)
            }
            .confirmationDialog("Delete “\(playlist.name)”?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete Playlist", role: .destructive) { services.library.deletePlaylist(playlist.id) }
            }
    }
}
