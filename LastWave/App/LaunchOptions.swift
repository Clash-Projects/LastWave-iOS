import Foundation

/// Launch arguments CI uses for screenshots: `-demo YES -screen nowPlaying`.
struct LaunchOptions: Sendable {
    enum Screen: String, CaseIterable, Sendable {
        case home, search, searchResults, stats, statsEnd, playlist, album, artist
        case library, likedSongs, history, savedAlbums, savedArtists, userPlaylist, playlistPicker
        case nowPlaying, nowMixing, mixDetail, lyrics, lyricShare, lyricOptions, queue
        case podcasts, podcast, recognition, jam
        case downloads, addons, equalizer, headphones, mixing, settings, profile, scrobbling, accounts, importing
        /// Host screens for the widget and Live Activity views, which cannot be opened directly.
        case widgets, liveActivity
    }

    var isDemo: Bool
    var screen: Screen?

    init(defaults: UserDefaults = .standard) {
        isDemo = defaults.bool(forKey: "demo")
        screen = defaults.string(forKey: "screen").flatMap(Screen.init(rawValue:))
    }
}
