import Foundation

/// Launch arguments CI uses for screenshots: `-demo YES -screen nowPlaying`.
struct LaunchOptions: Sendable {
    enum Screen: String, CaseIterable, Sendable {
        case home, search, searchResults, library, playlist, album, artist
        case nowPlaying, lyrics, queue
        case downloads, addons, equalizer, settings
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
