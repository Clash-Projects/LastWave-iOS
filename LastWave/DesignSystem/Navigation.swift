import Observation
import SwiftUI

enum AppTab: String, CaseIterable, Hashable {
    case home, explore, radio, library, search
}

enum Route: Hashable {
    case album(AlbumSummary)
    case artist(ArtistSummary)
    case playlist(PlaylistSummary)
    case userPlaylist(UserPlaylist.ID)
    case likedSongs, history, downloads, localMusic, savedAlbums, savedArtists
    case settings, profile, addons, equalizer, headphones, mixing, scrobbling, accounts, importing
    case customizeHome, cachedSongs, appleMusicLibrary, diagnosticLog
    case settingsFolder(SettingsFolder)
    /// Playlists of a connected account, to import from.
    case accountPlaylists(MusicService)
    case podcasts, recognition, jam, stats
    case podcast(PodcastShow)
}

/// Settings folders, BitChord-style: one row per folder, subpage per folder.
enum SettingsFolder: String, CaseIterable, Hashable {
    case playback, audio, library, appearance, content, storage, miscellaneous, advanced, integrations, about
    var title: String {
        switch self {
        case .playback: "Playback"
        case .audio: "Audio"
        case .library: "Library & Downloads"
        case .appearance: "Appearance"
        case .content: "Content Preferences"
        case .storage: "Storage"
        case .miscellaneous: "Miscellaneous"
        case .advanced: "Advanced"
        case .integrations: "Integrations"
        case .about: "Updates & About"
        }
    }
    var symbol: String {
        switch self {
        case .playback: "play.circle"
        case .audio: "slider.horizontal.3"
        case .library: "externaldrive"
        case .appearance: "circle.lefthalf.filled"
        case .content: "rectangle.3.group"
        case .storage: "internaldrive"
        case .miscellaneous: "ellipsis.circle"
        case .advanced: "flask"
        case .integrations: "puzzlepiece.extension"
        case .about: "arrow.down.circle"
        }
    }
    var detail: String {
        switch self {
        case .playback: "Gestures, covers, lyrics, Live Activities"
        case .audio: "Quality, equalizer, Automix, spatial"
        case .library: "Downloads, Smart Cache, backup"
        case .appearance: "Theme, font and app icon"
        case .content: "Customize Home, Speed Dial, sections"
        case .storage: "Cache, local music, Apple Music library"
        case .miscellaneous: "Swipe, player, screen and queue"
        case .advanced: "Experimental features and diagnostics"
        case .integrations: "Accounts, addons, scrobbling, Jam"
        case .about: "Version, updates, credits"
        }
    }
}

/// Where the user is. Views get it with `@Environment(Navigator.self)`.
@MainActor
@Observable
final class Navigator {
    var tab: AppTab = .home
    var paths: [AppTab: [Route]] = [:]
    var isNowPlayingOpen = false
    /// Songs waiting for the "Add to Playlist" sheet.
    var playlistPicker: PlaylistPicker?
    /// The song whose video is on screen.
    var video: Track?
    /// Text in the search field; set it to open Search with results.
    var searchQuery = ""
    /// Opens the page that shares lyrics, for screenshots.
    var sharesLyrics = false
    /// Opens the page with the source and the translation of the lyrics.
    var showsLyricsOptions = false
    /// Opens Stats at its last cards, for screenshots.
    var showsStatsEnd = false
    /// The room of an invitation that was opened.
    var jamCode = ""
    /// Sheet Now Playing opens with, set by screenshots.
    var nowPlayingPanel: NowPlayingPanel?

    struct PlaylistPicker: Identifiable {
        let id = UUID()
        let tracks: [Track]
    }

    enum NowPlayingPanel: Hashable { case lyrics, queue }

    /// Pushes on the current tab and closes the player if it is covering it.
    func open(_ route: Route) {
        isNowPlayingOpen = false
        paths[tab, default: []].append(route)
    }

    /// Goes back to the import page when it is under the current one.
    func showImport() {
        if let index = paths[tab]?.lastIndex(of: .importing) {
            paths[tab]?.removeSubrange((index + 1)...)
        } else {
            open(.importing)
        }
    }

    func path(for tab: AppTab) -> Binding<[Route]> {
        Binding { self.paths[tab] ?? [] } set: { self.paths[tab] = $0 }
    }
}

extension View {
    /// Attach once per `NavigationStack`.
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .album(let album): AlbumView(summary: album)
            case .artist(let artist): ArtistView(summary: artist)
            case .playlist(let playlist): PlaylistView(summary: playlist)
            case .userPlaylist(let id): UserPlaylistView(id: id)
            case .likedSongs: LikedSongsView()
            case .history: HistoryView()
            case .downloads: DownloadsView()
            case .localMusic: LocalMusicView()
            case .savedAlbums: SavedAlbumsView()
            case .savedArtists: SavedArtistsView()
            case .settings: SettingsView()
            case .settingsFolder(let folder): SettingsFolderView(folder: folder)
            case .profile: ProfileView()
            case .addons: AddonsView()
            case .equalizer: EqualizerView()
            case .headphones: HeadphonesView()
            case .mixing: MixingView()
            case .scrobbling: ScrobblingView()
            case .accounts: AccountsView()
            case .importing: ImportView()
            case .accountPlaylists(let service): AccountPlaylistsView(service: service)
            case .podcasts: PodcastsView()
            case .podcast(let show): PodcastView(show: show)
            case .recognition: RecognitionView()
            case .jam: JamView()
            case .stats: StatsView()
            case .customizeHome: CustomizeHomeView()
            case .cachedSongs: CachedSongsView()
            case .appleMusicLibrary: AppleMusicLibraryView()
            case .diagnosticLog: DiagnosticLogView()
            }
        }
    }
}
