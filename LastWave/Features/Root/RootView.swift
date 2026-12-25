import SwiftUI

struct RootView: View {
    let initialScreen: LaunchOptions.Screen?

    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigator = Navigator()
    @Namespace private var zoom

    var body: some View {
        Group {
            switch initialScreen {
            case .widgets: WidgetPreviewScreen(content: .widgets)
            case .liveActivity: WidgetPreviewScreen(content: .liveActivity)
            default: shell
            }
        }
        .environment(navigator)
        .onChange(of: scenePhase, initial: true) { if scenePhase == .active { services.sync.refresh() } }
        .onOpenURL { navigator.open($0, hasSong: services.player.current != nil) }
    }

    private var shell: some View {
        TabView(selection: $navigator.tab) {
            stack(.home) { HomeView() }.tag(AppTab.home)
            stack(.search) { SearchView() }.tag(AppTab.search)
            stack(.stats) { StatsView() }.tag(AppTab.stats)
            stack(.library) { LibraryView() }.tag(AppTab.library)
        }
        .overlay {
            BottomBar(zoom: zoom)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.keyboard)
        }
        .fullScreenCover(isPresented: $navigator.isNowPlayingOpen) {
            NowPlayingView()
                .sharedSheets(navigator, isActive: navigator.isNowPlayingOpen)
                .growsFromMiniPlayer(in: zoom)
        }
        .sharedSheets(navigator, isActive: !navigator.isNowPlayingOpen)
        .onAppear {
            guard let initialScreen else { return }
            // Far enough into the song for the wave to be seen.
            if initialScreen == .nowPlaying { services.player.seek(to: services.player.duration * 0.6) }
            withTransaction(\.disablesAnimations, true) {
                navigator.show(initialScreen, userPlaylist: services.library.playlists.first?.id)
            }
        }
    }

    private func stack(_ tab: AppTab, @ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: navigator.path(for: tab)) {
            root().routeDestinations()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Lists scroll clear of the bar, which lies over all tabs.
            Color.clear.frame(height: BottomBar.height(hasSong: services.player.current != nil))
        }
        .toolbar(.hidden, for: .tabBar)
    }
}

private extension View {
    @ViewBuilder
    func growsFromMiniPlayer(in zoom: Namespace.ID) -> some View {
        if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: MiniPlayer.zoomID, in: zoom)) } else { self }
    }

    /// Attached to the shell and to Now Playing: a sheet can only appear above the screen that presents it.
    func sharedSheets(_ navigator: Navigator, isActive: Bool) -> some View {
        sheet(item: Binding { isActive ? navigator.playlistPicker : nil } set: { navigator.playlistPicker = $0 }) { picker in
            PlaylistPickerView(tracks: picker.tracks)
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(item: Binding { isActive ? navigator.video : nil } set: { navigator.video = $0 }) { VideoScreen(track: $0) }
    }
}

extension Navigator {
    /// Opens a screen by name, for screenshots.
    func show(_ screen: LaunchOptions.Screen, userPlaylist: UserPlaylist.ID? = nil) {
        switch screen {
        case .home, .widgets, .liveActivity: break
        case .search: tab = .search
        case .searchResults:
            tab = .search
            searchQuery = "mira vale"
        case .stats: tab = .stats
        case .statsEnd: (tab, showsStatsEnd) = (.stats, true)
        case .library: tab = .library
        case .downloads: openLibrary(.downloads)
        case .likedSongs: openLibrary(.likedSongs)
        case .history: openLibrary(.history)
        case .savedAlbums: openLibrary(.savedAlbums)
        case .savedArtists: openLibrary(.savedArtists)
        case .userPlaylist: if let userPlaylist { openLibrary(.userPlaylist(userPlaylist)) }
        case .playlistPicker:
            tab = .library
            playlistPicker = .init(tracks: Array(DemoContent.tracks.prefix(1)))
        case .playlist: paths[.home] = DemoContent.playlists.prefix(1).map(Route.playlist)
        case .album: paths[.home] = DemoContent.albums.prefix(1).map(Route.album)
        case .artist: paths[.home] = DemoContent.artists.prefix(1).map(Route.artist)
        case .settings: paths[.home] = [.settings]
        case .profile: paths[.home] = [.settings, .profile]
        case .addons: paths[.home] = [.settings, .addons]
        case .equalizer: paths[.home] = [.settings, .equalizer]
        case .headphones: paths[.home] = [.settings, .headphones]
        case .mixing: paths[.home] = [.settings, .mixing]
        case .scrobbling: paths[.home] = [.settings, .scrobbling]
        case .accounts: paths[.home] = [.settings, .accounts]
        case .importing: paths[.home] = [.settings, .importing]
        case .podcasts: openLibrary(.podcasts)
        case .podcast: paths[.library] = DemoContent.podcasts.prefix(1).map(Route.podcast); tab = .library
        case .recognition: (tab, paths[.search]) = (.search, [.recognition])
        case .jam: paths[.home] = [.jam]
        case .nowPlaying, .nowMixing, .mixDetail: isNowPlayingOpen = true
        case .lyrics, .lyricShare, .lyricOptions:
            sharesLyrics = screen == .lyricShare
            showsLyricsOptions = screen == .lyricOptions
            nowPlayingPanel = .lyrics
            isNowPlayingOpen = true
        case .queue:
            nowPlayingPanel = .queue
            isNowPlayingOpen = true
        }
    }

    /// Links from the widgets and the Live Activity.
    func open(_ url: URL, hasSong: Bool) {
        switch url {
        case AppLink.nowPlaying: isNowPlayingOpen = hasSong
        case AppLink.home:
            isNowPlayingOpen = false
            tab = .home
        case _ where url.host() == "jam":
            // Joining stays a tap away, so that a link alone never tells anybody a name.
            isNowPlayingOpen = false
            jamCode = JamLink.code(in: url.query() ?? "")
            if paths[tab]?.last != .jam { open(.jam) }
        default: break
        }
    }

    private func openLibrary(_ route: Route) {
        tab = .library
        paths[.library] = [route]
    }
}
