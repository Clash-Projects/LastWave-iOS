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
    let playCache: PlayCache
    let addons: any AddonManaging
    let listens: any ListenHistoryProviding
    let scrobbler: any Scrobbling
    let accounts: any AccountManaging
    let sync: any LibrarySyncing
    let historySync: any HistorySyncing
    let importer: any PlaylistImporting
    let canvases: any CanvasProviding
    let videos: any VideoProviding
    let headphones: any HeadphoneProviding
    let podcasts: any PodcastCatalog
    let podcastStore: any PodcastStoring
    let recognizer: any SongRecognizing
    let jam: any JamProviding
    let covers: CoverStore
    let localMusic: LocalMusicStore
    /// Kept alive here; it feeds the widgets and the Live Activity.
    @ObservationIgnored private var bridge: NowPlayingBridge?
    @ObservationIgnored private var reporter: PlayReporter?

    init(
        settings: AppSettings,
        catalog: any MusicCatalog,
        lyrics: any LyricsProviding,
        player: any PlayerControlling,
        library: any LibraryStoring,
        downloads: any DownloadManaging,
        playCache: PlayCache,
        addons: any AddonManaging,
        listens: any ListenHistoryProviding,
        scrobbler: any Scrobbling,
        accounts: any AccountManaging,
        sync: any LibrarySyncing,
        historySync: any HistorySyncing,
        importer: any PlaylistImporting,
        canvases: any CanvasProviding,
        videos: any VideoProviding,
        headphones: any HeadphoneProviding,
        podcasts: any PodcastCatalog,
        podcastStore: any PodcastStoring,
        recognizer: any SongRecognizing,
        jam: any JamProviding,
        covers: CoverStore,
        localMusic: LocalMusicStore
    ) {
        self.settings = settings
        self.catalog = catalog
        self.lyrics = lyrics
        self.player = player
        self.library = library
        self.downloads = downloads
        self.playCache = playCache
        self.addons = addons
        self.listens = listens
        self.scrobbler = scrobbler
        self.accounts = accounts
        self.sync = sync
        self.historySync = historySync
        self.importer = importer
        self.canvases = canvases
        self.videos = videos
        self.headphones = headphones
        self.podcasts = podcasts
        self.podcastStore = podcastStore
        self.recognizer = recognizer
        self.jam = jam
        self.covers = covers
        self.localMusic = localMusic
    }

    static func make(for options: LaunchOptions) -> AppServices { options.isDemo ? .demo() : .live() }

    private static func live() -> AppServices {
        let settings = AppSettings()
        let accounts = AccountStore()
        let catalog = YouTubeCatalog(listener: accounts.session)
        let lyrics = LyricsRepository(preferences: { LyricsPreferences.current() })
        let library = LibraryStore()
        let podcastStore = PodcastStore()
        let addons = AddonStore()
        let youTube = YouTubeStreamResolver(session: accounts.session, token: { await YouTubeAttestation.shared.token(for: $0, visitor: $1, isAccepted: $2) })
        let canvases = CanvasRepository(spotify: { await accounts.connectedSpotify })
        let covers = CoverStore(finder: CoverFinder(catalog: catalog))
        let downloads = DownloadManager(
            resolver: FallbackStreamResolver(sources: [AddonStreamResolver(store: addons, forDownloads: true), youTube]),
            writer: HybridFileWriter(),
            settings: settings,
            lyrics: lyrics,
            canvases: canvases,
            covers: covers
        )
        let playCache = PlayCache(settings: settings)
        let player = PlayerEngine(
            resolver: FallbackStreamResolver(sources: [AddonStreamResolver(store: addons), youTube]), backup: youTube,
            addon: AddonStreamResolver(store: addons),
            catalog: catalog, library: library, downloads: downloads, settings: settings, playCache: playCache, lyrics: lyrics,
            podcasts: podcastStore, covers: covers
        )
        let scrobbler = Scrobbler()
        let listens = ListenStore(scrobbler: scrobbler)
        let historySync = HistorySync(accounts: accounts, library: library)
        let services = AppServices(
            settings: settings, catalog: catalog, lyrics: lyrics, player: player, library: library, downloads: downloads, playCache: playCache, addons: addons,
            listens: listens, scrobbler: scrobbler, accounts: accounts, sync: LibrarySync(accounts: accounts, library: library),
            historySync: historySync,
            importer: PlaylistImporter(catalog: catalog, library: library, accounts: accounts),
            canvases: canvases, videos: MusicVideoFinder(catalog: catalog, resolver: youTube),
            headphones: HeadphoneCatalog(), podcasts: catalog, podcastStore: podcastStore, recognizer: SongRecognizer(),
            jam: JamSession(player: player, catalog: catalog), covers: covers, localMusic: LocalMusicStore()
        )
        let reporter = PlayReporter(listens: listens, scrobbler: scrobbler, history: historySync)
        player.observer = reporter
        services.reporter = reporter
        let bridge = NowPlayingBridge(player: player, library: library, lyrics: lyrics, settings: settings)
        bridge.start()
        services.bridge = bridge
        return services
    }
}
