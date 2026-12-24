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

    static func make(for options: LaunchOptions) -> AppServices {
        // The live services replace this once their tracks are merged.
        .demo()
    }
}
