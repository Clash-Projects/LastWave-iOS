import SwiftUI

struct RootView: View {
    let initialScreen: LaunchOptions.Screen?

    @Environment(AppServices.self) private var services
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
        .onOpenURL { navigator.open($0, hasSong: services.player.current != nil) }
    }

    private var shell: some View {
        TabView(selection: $navigator.tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                stack(.home) { HomeView() }
            }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) {
                stack(.search) { SearchView() }
            }
            Tab("Stats", systemImage: "chart.bar.fill", value: AppTab.stats) {
                stack(.stats) { StatsView() }
            }
            Tab("Library", systemImage: "square.stack.fill", value: AppTab.library) {
                stack(.library) { LibraryView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .modifier(MiniPlayerAccessory(tab: navigator.tab, zoom: zoom))
        .fullScreenCover(isPresented: $navigator.isNowPlayingOpen) {
            NowPlayingView()
                .playlistPickerSheet(navigator, isActive: navigator.isNowPlayingOpen)
                .navigationTransition(.zoom(sourceID: navigator.tab, in: zoom))
        }
        .playlistPickerSheet(navigator, isActive: !navigator.isNowPlayingOpen)
        .onAppear {
            guard let initialScreen else { return }
            withTransaction(\.disablesAnimations, true) {
                navigator.show(initialScreen, userPlaylist: services.library.playlists.first?.id)
            }
        }
    }

    private func stack(_ tab: AppTab, @ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: navigator.path(for: tab)) {
            root().routeDestinations()
        }
        .modifier(FloatingMiniPlayer(tab: tab, zoom: zoom))
    }
}

/// iOS 26: the mini player is the tab bar's own accessory.
private struct MiniPlayerAccessory: ViewModifier {
    let tab: AppTab
    let zoom: Namespace.ID

    @Environment(AppServices.self) private var services

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content
                .tabViewBottomAccessory(isEnabled: services.player.current != nil) { AccessoryMiniPlayer(tab: tab, zoom: zoom) }
                .tabBarMinimizeBehavior(.onScrollDown)
        } else if #available(iOS 26, *) {
            // 26.0 cannot hide the accessory without rebuilding every tab, so it says "Not Playing" there.
            content
                .tabViewBottomAccessory { AccessoryMiniPlayer(tab: tab, zoom: zoom) }
                .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
    }
}

@available(iOS 26, *)
private struct AccessoryMiniPlayer: View {
    let tab: AppTab
    let zoom: Namespace.ID

    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View { MiniPlayer(tab: tab, zoom: zoom, isInline: placement == .inline) }
}

/// iOS 18: the mini player floats above the tab bar and lists scroll clear of it.
private struct FloatingMiniPlayer: ViewModifier {
    let tab: AppTab
    let zoom: Namespace.ID

    @Environment(AppServices.self) private var services

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if services.player.current != nil {
                    MiniPlayer(tab: tab, zoom: zoom)
                        .frame(height: 56)
                        .frame(maxWidth: 560)
                        .floatingGlass(in: .rect(cornerRadius: 14, style: .continuous))
                        .padding(8)
                }
            }
        }
    }
}

private extension View {
    /// Attached to the shell and to Now Playing: a sheet can only appear above the screen that presents it.
    func playlistPickerSheet(_ navigator: Navigator, isActive: Bool) -> some View {
        sheet(item: Binding { isActive ? navigator.playlistPicker : nil } set: { navigator.playlistPicker = $0 }) { picker in
            PlaylistPickerView(tracks: picker.tracks)
                .presentationDetents([.medium, .large])
        }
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
        case .addons: paths[.home] = [.settings, .addons]
        case .equalizer: paths[.home] = [.settings, .equalizer]
        case .scrobbling: paths[.home] = [.settings, .scrobbling]
        case .nowPlaying: isNowPlayingOpen = true
        case .lyrics:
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
        default: break
        }
    }

    private func openLibrary(_ route: Route) {
        tab = .library
        paths[.library] = [route]
    }
}
