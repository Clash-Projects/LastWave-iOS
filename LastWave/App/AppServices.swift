import Foundation
import Observation

/// Everything the UI talks to. Views get it with `@Environment(AppServices.self)`.
@MainActor
@Observable
final class AppServices {
    let settings: AppSettings
    let catalog: any MusicCatalog
    let lyrics: any LyricsProviding
    let player: any PlayerControlling
    let library: any LibraryStoring
    let downloads: any DownloadManaging
    let addons: any AddonManaging
    /// Kept alive here; it feeds the widgets and the Live Activity.
    @ObservationIgnored private var bridge: NowPlayingBridge?

    init(
        settings: AppSettings,
        catalog: any MusicCatalog,
        lyrics: any LyricsProviding,
        player: any PlayerControlling,
        library: any LibraryStoring,
        downloads: any DownloadManaging,
        addons: any AddonManaging
    ) {
        self.settings = settings
        self.catalog = catalog
        self.lyrics = lyrics
        self.player = player
        self.library = library
        self.downloads = downloads
        self.addons = addons
    }

    static func make(for options: LaunchOptions) -> AppServices { options.isDemo ? .demo() : .live() }

    private static func live() -> AppServices {
        let settings = AppSettings()
        let catalog = YouTubeCatalog()
        let lyrics = LyricsRepository()
        let library = LibraryStore()
        let addons = AddonStore()
        let youTube = YouTubeStreamResolver()
        let downloads = DownloadManager(
            resolver: FallbackStreamResolver(sources: [AddonStreamResolver(store: addons, forDownloads: true), youTube]),
            writer: HybridFileWriter(),
            settings: settings
        )
        let player = PlayerEngine(
            resolver: FallbackStreamResolver(sources: [AddonStreamResolver(store: addons), youTube]),
            catalog: catalog, library: library, downloads: downloads, settings: settings
        )
        let services = AppServices(
            settings: settings, catalog: catalog, lyrics: lyrics, player: player, library: library, downloads: downloads, addons: addons
        )
        let bridge = NowPlayingBridge(player: player, library: library, lyrics: lyrics, settings: settings)
        bridge.start()
        services.bridge = bridge
        return services
    }
}
