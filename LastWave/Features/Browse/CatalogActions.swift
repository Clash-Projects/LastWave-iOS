import SwiftUI

// What a catalogue item shows, where it leads and what can be done with it, shared by the browse screens.

extension Collection where Element == ArtistRef {
    var line: String { map(\.name).formatted(.list(type: .and, width: .narrow)) }
}

extension CatalogItem {
    var title: String {
        switch self {
        case .track(let track): track.title
        case .album(let album): album.title
        case .artist(let artist): artist.name
        case .playlist(let playlist): playlist.title
        }
    }

    var artworkURL: URL? {
        switch self {
        case .track(let track): track.artworkURL
        case .album(let album): album.artworkURL
        case .artist(let artist): artist.artworkURL
        case .playlist(let playlist): playlist.artworkURL
        }
    }

    var isExplicit: Bool {
        switch self {
        case .track(let track): track.isExplicit
        case .album(let album): album.isExplicit
        case .artist, .playlist: false
        }
    }

    var isArtist: Bool { if case .artist = self { true } else { false } }
    var track: Track? { if case .track(let track) = self { track } else { nil } }

    /// Nil for songs, which play instead of opening a page.
    var route: Route? {
        switch self {
        case .track: nil
        case .album(let album): .album(album)
        case .artist(let artist): .artist(artist)
        case .playlist(let playlist): .playlist(playlist)
        }
    }

    var link: URL? {
        switch self {
        case .track(let track): URL(string: "https://music.youtube.com/watch?v=\(track.id)")
        case .album(let album): URL(string: "https://music.youtube.com/browse/\(album.id)")
        case .artist(let artist): URL(string: "https://music.youtube.com/channel/\(artist.id)")
        case .playlist(let playlist): URL(string: "https://music.youtube.com/playlist?list=\(playlist.id)")
        }
    }

    /// Second line of a card. `pageArtist` is the artist whose page shows it, whose name would only repeat.
    func caption(on pageArtist: ArtistSummary.ID? = nil) -> String? {
        switch self {
        case .track(let track): track.artistLine
        case .album(let album):
            if album.artists.isEmpty || (album.year != nil && album.artists.first?.id == pageArtist && pageArtist != nil) {
                album.year
            } else {
                album.artists.line
            }
        case .artist(let artist): artist.subtitle
        case .playlist(let playlist): playlist.subtitle
        }
    }

    /// Second line where kinds are mixed, for example "Album · Mira Vale".
    var labelledCaption: String {
        let kind = switch self {
        case .track(let track): track.isVideo ? "Video" : "Song"
        case .album: "Album"
        case .artist: "Artist"
        case .playlist: "Playlist"
        }
        guard let caption = caption(), !caption.isEmpty else { return kind }
        // The catalogue's own playlist lines often start with the kind.
        return caption.hasPrefix(kind) ? caption : "\(kind) · \(caption)"
    }
}

extension MusicCatalog {
    /// The songs that Play means for an item.
    func tracks(of item: CatalogItem) async throws -> [Track] {
        let tracks = switch item {
        case .track(let track): [track]
        case .album(let album): try await self.album(id: album.id).tracks
        case .artist(let artist): try await self.artist(id: artist.id).topTracks
        case .playlist(let playlist): try await self.playlist(id: playlist.id).tracks
        }
        if tracks.isEmpty { throw LastWaveError.notFound("There are no songs here.") }
        return tracks
    }
}

extension PlayerControlling {
    /// Plays from the top in order, or from a random song with shuffle on.
    func play(_ tracks: [Track], shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        setShuffled(shuffled)
        play(tracks, startingAt: shuffled ? Int.random(in: tracks.indices) : 0)
    }
}

extension View {
    /// The context menu of a card or row that stands for a catalogue item.
    func itemActions(_ item: CatalogItem) -> some View { modifier(ItemActions(item: item)) }

    /// Swipe right to queue a song, as in Apple Music. With Play Next on
    /// Swipe on, a full swipe queues it next straight away; off, both
    /// actions wait for a tap.
    func queueSwipe(_ track: Track, player: any PlayerControlling, playNextOnSwipe: Bool = true) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: playNextOnSwipe) {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext([track]) }.tint(.indigo)
            if !playNextOnSwipe {
                Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { player.append([track]) }.tint(.orange)
            }
        }
    }
}

private struct ItemActions: ViewModifier {
    let item: CatalogItem

    @Environment(AppServices.self) private var services
    @State private var failure: String?

    func body(content: Content) -> some View {
        if case .track(let track) = item {
            content.contextMenu { TrackMenu(track: track) }
        } else {
            content
                .contextMenu {
                    Button("Play", systemImage: "play") { withTracks { services.player.play($0, shuffled: false) } }
                    Button("Shuffle", systemImage: "shuffle") { withTracks { services.player.play($0, shuffled: true) } }
                    SaveButton(item: item, withTracks: withTracks)
                }
                .alert("Something Went Wrong", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
                } message: {
                    Text(failure ?? "")
                }
        }
    }

    private func withTracks(_ action: @escaping @MainActor ([Track]) -> Void) {
        Task {
            do {
                action(try await services.catalog.tracks(of: item))
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// Saves an album or artist, or takes it out again. A playlist is saved as a copy.
struct SaveButton: View {
    let item: CatalogItem
    /// Hands over the item's songs, loading them first if needed.
    let withTracks: @MainActor (@escaping @MainActor ([Track]) -> Void) -> Void

    @Environment(AppServices.self) private var services

    var body: some View {
        let library = services.library
        if case .playlist(let playlist) = item {
            // shortcut: the copy is found again by its name, until LibraryStoring can save catalogue playlists.
            let isSaved = library.playlists.contains { $0.name == playlist.title }
            Button(isSaved ? "Saved to Library" : "Save to Library", systemImage: isSaved ? "checkmark" : "plus") {
                withTracks { library.createPlaylist(named: playlist.title, tracks: $0) }
            }
            .disabled(isSaved)
        } else {
            let isSaved = library.isSaved(item)
            Button(isSaved ? "Remove from Library" : "Save to Library", systemImage: isSaved ? "checkmark" : "plus") {
                library.setSaved(item, !isSaved)
            }
        }
    }
}
