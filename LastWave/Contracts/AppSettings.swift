import Foundation
import Observation
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: Self { self }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct EqualizerSettings: Codable, Hashable, Sendable {
    static let frequencies: [Double] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    static let gainRange: ClosedRange<Double> = -12...12

    var isEnabled = false
    /// In dB.
    var preamp = 0.0
    /// In dB, one per entry of `frequencies`.
    var gains = Array(repeating: 0.0, count: EqualizerSettings.frequencies.count)
}

/// How one song follows another.
enum SongTransition: String, CaseIterable, Sendable {
    case gapless, crossfade, automix
}

enum AccentIntensity: String, CaseIterable, Identifiable, Sendable {
    case subtle, balanced, vivid
    var id: Self { self }
    var saturation: Double { switch self { case .subtle: 0.6; case .balanced: 1; case .vivid: 1.4 } }
    var title: String { rawValue.capitalized }
}

enum ArtworkCorner: String, CaseIterable, Identifiable, Sendable {
    case square, rounded, round
    var id: Self { self }
    var factor: Double { switch self { case .square: 0.25; case .rounded: 1; case .round: 1.9 } }
    var title: String { rawValue.capitalized }
}

enum PlayerBackground: String, CaseIterable, Identifiable, Sendable {
    case artwork, gradient, black
    var id: Self { self }
    var title: String { switch self { case .artwork: "Artwork Blur"; case .gradient: "Gradient"; case .black: "Pure Black" } }
}

enum TabBarLabels: String, CaseIterable, Identifiable, Sendable {
    case selected, always, icons
    var id: Self { self }
    var title: String { switch self { case .selected: "Selected"; case .always: "Always"; case .icons: "Icons Only" } }
}

/// How loud normalized songs sit overall, like Spotify's volume level.
enum LoudnessLevel: String, CaseIterable, Identifiable, Sendable {
    case quiet, normal, loud
    var id: Self { self }
    var title: String { rawValue.capitalized }
    /// Extra gain in dB on top of each song's loudness correction.
    var offset: Double { switch self { case .quiet: -4; case .normal: 0; case .loud: 3 } }
}

/// Where recommendations come from, like the desktop app: Spotify when
/// connected, YouTube Music otherwise. `auto` is that desktop behaviour;
/// the others pin one source (Spotify still falls back to YouTube when
/// it is not connected or gives nothing).
enum RecommendationProvider: String, CaseIterable, Identifiable, Sendable {
    case auto, spotify, youTube
    var id: Self { self }
    var title: String {
        switch self {
        case .auto: "Auto"
        case .spotify: "Spotify"
        case .youTube: "YouTube Music"
        }
    }
    var detail: String {
        switch self {
        case .auto: "Spotify when connected, otherwise YouTube Music"
        case .spotify: "From your Spotify taste, YouTube Music as fallback"
        case .youTube: "YouTube Music only"
        }
    }
}

/// Where the listener's name and photo come from.
enum ProfileSource: String, CaseIterable, Sendable {
    case youTube, device
}

@MainActor
@Observable
final class AppSettings {
    var appearance: AppearanceMode { didSet { store.set(appearance.rawValue, forKey: "appearance") } }
    var accentIntensity: AccentIntensity { didSet { store.set(accentIntensity.rawValue, forKey: "accentIntensity"); WaveTheme.setIntensity(accentIntensity) } }
    /// Picking an app icon also sets the accent theme.
    var iconThemeLinked: Bool { didSet { store.set(iconThemeLinked, forKey: "iconThemeLinked") } }
    var artworkCorner: ArtworkCorner { didSet { store.set(artworkCorner.rawValue, forKey: "artworkCorner") } }
    var playerBackground: PlayerBackground { didSet { store.set(playerBackground.rawValue, forKey: "playerBackground") } }
    var tabBarLabels: TabBarLabels { didSet { store.set(tabBarLabels.rawValue, forKey: "tabBarLabels") } }
    /// Solid surfaces instead of glass/blur, on top of the system setting.
    var reduceTransparency: Bool { didSet { store.set(reduceTransparency, forKey: "reduceTransparency") } }
    /// Player artwork fills the whole screen edge to edge, no rounded frame;
    /// the controls float over it on glass.
    var framelessPlayer: Bool { didSet { store.set(framelessPlayer, forKey: "framelessPlayer") } }
    /// Hides the iOS status bar (clock, signal, battery) in the player.
    var hideStatusBarInPlayer: Bool { didSet { store.set(hideStatusBarInPlayer, forKey: "hideStatusBarInPlayer") } }
    var wifiQuality: AudioQuality { didSet { store.set(wifiQuality.rawValue, forKey: "wifiQuality") } }
    var cellularQuality: AudioQuality { didSet { store.set(cellularQuality.rawValue, forKey: "cellularQuality") } }
    var downloadQuality: AudioQuality { didSet { store.set(downloadQuality.rawValue, forKey: "downloadQuality") } }
    var downloadsOnCellular: Bool { didSet { store.set(downloadsOnCellular, forKey: "downloadsOnCellular") } }
    /// Keeps the most played songs downloaded, within `smartCacheCapMB`.
    var smartCacheEnabled: Bool { didSet { store.set(smartCacheEnabled, forKey: "smartCacheEnabled") } }
    var smartCacheCapMB: Int { didSet { store.set(smartCacheCapMB, forKey: "smartCacheCapMB") } }
    /// Songs that were streamed are kept for offline replay, within `playCacheCapMB`.
    var playCacheEnabled: Bool { didSet { store.set(playCacheEnabled, forKey: "playCacheEnabled") } }
    var playCacheCapMB: Int { didSet { store.set(playCacheCapMB, forKey: "playCacheCapMB") } }
    /// Keeps playing similar songs when the queue ends.
    var autoplay: Bool { didSet { store.set(autoplay, forKey: "autoplay") } }
    var transition: SongTransition { didSet { store.set(SongTransition.gapless.rawValue, forKey: "transition") } }
    /// In seconds.
    var crossfade: Double { didSet { store.set(crossfade, forKey: "crossfade") } }
    /// In seconds; nil lets Automix decide.
    var automixLength: Double? { didSet { store.set(automixLength, forKey: "automixLength") } }
    var matchesBeats: Bool { didSet { store.set(true, forKey: "matchesBeats") } }
    /// How boldly Automix blends: subtle, balanced, or DJ.
    var automixIntensity: AutomixIntensity { didSet { store.set(AutomixIntensity.balanced.rawValue, forKey: "automixIntensity") } }
    /// Spotify-style: order the queue by tempo/key/energy so transitions land.
    var smartArrange: Bool { didSet { store.set(false, forKey: "smartArrange") } }
    var normalizeLoudness: Bool { didSet { store.set(normalizeLoudness, forKey: "normalizeLoudness") } }
    /// Overall level normalized songs are brought to.
    var loudnessLevel: LoudnessLevel { didSet { store.set(loudnessLevel.rawValue, forKey: "loudnessLevel") } }
    var showRomanizedLyrics: Bool { didSet { store.set(showRomanizedLyrics, forKey: "showRomanizedLyrics") } }
    var translatesLyrics: Bool { didSet { store.set(translatesLyrics, forKey: "translatesLyrics") } }
    /// Spotify-style single current lyric line on the player; tap opens full lyrics.
    var showsLyricLine: Bool { didSet { store.set(showsLyricLine, forKey: "showsLyricLine") } }
    /// A `LyricsLanguage`; empty for the language of the device.
    var lyricsLanguage: String { didSet { store.set(lyricsLanguage, forKey: "lyricsLanguage") } }
    /// Auto finds the best-timed lyrics; Custom follows `lyricsProviderOrder`.
    var lyricsProviderMode: LyricsProviderMode { didSet { store.set(lyricsProviderMode.rawValue, forKey: "lyricsProviderMode") } }
    var lyricsProviderOrder: [LyricsSource] { didSet { store.set(lyricsProviderOrder.map(\.rawValue), forKey: "lyricsProviderOrder") } }
    var lyricsDisabledProviders: [LyricsSource] { didSet { store.set(lyricsDisabledProviders.map(\.rawValue), forKey: "lyricsDisabledProviders") } }
    var lyricsStyle: LyricsStyle { didSet { store.set(lyricsStyle.rawValue, forKey: "lyricsStyle") } }
    var lyricsAlignment: LyricsAlignment { didSet { store.set(lyricsAlignment.rawValue, forKey: "lyricsAlignment") } }
    var miniLyricFont: MiniLyricFont { didSet { store.set(miniLyricFont.rawValue, forKey: "miniLyricFont") } }
    /// Original, romanization and translation together; off shows translation alone.
    var lyricsTranslationTogether: Bool { didSet { store.set(lyricsTranslationTogether, forKey: "lyricsTranslationTogether") } }
    /// Allows preparing an enhanced LRC to contribute from Lyrics Options.
    /// Nothing is uploaded automatically.
    var contributeLyrics: Bool { didSet { store.set(contributeLyrics, forKey: "contributeLyrics") } }
    var saveEnhancedLyricsWithDownloads: Bool { didSet { store.set(saveEnhancedLyricsWithDownloads, forKey: "saveEnhancedLyricsWithDownloads") } }
    /// Loops from Spotify or Apple Music in place of covers.
    var showsCanvas: Bool { didSet { store.set(showsCanvas, forKey: "showsCanvas") } }
    /// Swipe cover for next/previous, double-tap or pinch for lyrics, shake for shuffle.
    var gesturePlayer: Bool { didSet { store.set(gesturePlayer, forKey: "gesturePlayer") } }
    /// Animated artwork-derived motion when no real Canvas loop exists.
    var canvasMotion: Bool { didSet { store.set(canvasMotion, forKey: "canvasMotion") } }
    /// Karaoke vocal cut, 0...1. Mid-side reduction, not stem separation.
    var vocalCut: Double { didSet { store.set(vocalCut, forKey: "vocalCut") } }
    /// Stereo widening, 0...1.
    var stereoWidth: Double { didSet { store.set(stereoWidth, forKey: "stereoWidth") } }
    /// What others in a Jam see.
    var jamName: String { didSet { store.set(jamName, forKey: "jamName") } }
    var profileSource: ProfileSource { didSet { store.set(profileSource.rawValue, forKey: "profileSource") } }
    /// Recommendations source: Spotify when connected, YouTube fallback.
    var recommendationsProvider: RecommendationProvider { didSet { store.set(recommendationsProvider.rawValue, forKey: "recommendationsProvider") } }
    /// Name and photo set on this device. The photo is a small JPEG.
    var profileName: String { didSet { store.set(profileName, forKey: "profileName") } }
    var profilePhoto: Data? { didSet { store.set(profilePhoto, forKey: "profilePhoto") } }
    var liveActivities: Bool { didSet { store.set(liveActivities, forKey: "liveActivities") } }
    var equalizer: EqualizerSettings {
        didSet { store.set(try? JSONEncoder().encode(equalizer), forKey: "equalizer") }
    }

    /// Corrections by the name iOS gives the headphones.
    var headphones: [String: HeadphoneProfile] {
        didSet { store.set(try? JSONEncoder().encode(headphones), forKey: "headphones") }
    }
    /// Equalizer and volume by the name iOS gives the headphones.
    var headphoneSoundProfiles: [String: DeviceSoundProfile] {
        didSet { store.set(try? JSONEncoder().encode(headphoneSoundProfiles), forKey: "headphoneSoundProfiles") }
    }
    /// Applies a saved profile when its headphones connect.
    var headphoneAutoApply: Bool { didSet { store.set(headphoneAutoApply, forKey: "headphoneAutoApply") } }

    @ObservationIgnored private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            store.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool { store.object(forKey: key) as? Bool ?? fallback }

        appearance = value("appearance", .system)
        accentIntensity = value("accentIntensity", .balanced)
        iconThemeLinked = flag("iconThemeLinked", true)
        artworkCorner = value("artworkCorner", .rounded)
        playerBackground = value("playerBackground", .artwork)
        tabBarLabels = value("tabBarLabels", .selected)
        reduceTransparency = flag("reduceTransparency", false)
        framelessPlayer = flag("framelessPlayer", false)
        hideStatusBarInPlayer = flag("hideStatusBarInPlayer", false)
        wifiQuality = value("wifiQuality", .lossless)
        cellularQuality = value("cellularQuality", .high)
        downloadQuality = value("downloadQuality", .lossless)
        downloadsOnCellular = flag("downloadsOnCellular", false)
        smartCacheEnabled = flag("smartCacheEnabled", false)
        smartCacheCapMB = max(128, (store.object(forKey: "smartCacheCapMB") as? Int) ?? 2048)
        playCacheEnabled = flag("playCacheEnabled", true)
        playCacheCapMB = max(128, (store.object(forKey: "playCacheCapMB") as? Int) ?? 2048)
        autoplay = flag("autoplay", true)
        transition = value("transition", .gapless)
        crossfade = min(max((store.object(forKey: "crossfade") as? Double) ?? 6, 1), 12)
        automixLength = (store.object(forKey: "automixLength") as? Double).map { min(max($0, 4), 30) }
        matchesBeats = flag("matchesBeats", true)
        automixIntensity = value("automixIntensity", .balanced)
        smartArrange = flag("smartArrange", false)
        // One-time restore (2.11.1): the strengthened Automix overlapped songs
        // too much, so existing installs return to the initial behaviour too.
        // Runs once; whatever the listener picks afterwards sticks. Values are
        // written explicitly because property observers do not run in init.
        if !store.bool(forKey: "automixRestoredInitial") {
            store.set(true, forKey: "automixRestoredInitial")
            transition = .gapless
            automixLength = nil
            automixIntensity = .balanced
            matchesBeats = true
            smartArrange = false
            store.set(SongTransition.gapless.rawValue, forKey: "transition")
            store.removeObject(forKey: "automixLength")
            store.set(AutomixIntensity.balanced.rawValue, forKey: "automixIntensity")
            store.set(true, forKey: "matchesBeats")
            store.set(false, forKey: "smartArrange")
        }
        normalizeLoudness = flag("normalizeLoudness", true)
        loudnessLevel = value("loudnessLevel", .normal)
        showRomanizedLyrics = flag("showRomanizedLyrics", true)
        translatesLyrics = flag("translatesLyrics", false)
        showsLyricLine = flag("showsLyricLine", true)
        lyricsLanguage = store.string(forKey: "lyricsLanguage") ?? ""
        lyricsProviderMode = value("lyricsProviderMode", .auto)
        var providerOrder: [LyricsSource] = []
        for source in (store.stringArray(forKey: "lyricsProviderOrder") ?? []).compactMap(LyricsSource.init(rawValue:))
        where !providerOrder.contains(source) { providerOrder.append(source) }
        lyricsProviderOrder = providerOrder + LyricsSource.allCases.filter { !providerOrder.contains($0) }
        lyricsDisabledProviders = (store.stringArray(forKey: "lyricsDisabledProviders") ?? [])
            .compactMap(LyricsSource.init(rawValue:))
        lyricsStyle = value("lyricsStyle", .wave)
        lyricsAlignment = value("lyricsAlignment", .auto)
        miniLyricFont = value("miniLyricFont", .cursive)
        lyricsTranslationTogether = flag("lyricsTranslationTogether", true)
        contributeLyrics = flag("contributeLyrics", true)
        saveEnhancedLyricsWithDownloads = flag("saveEnhancedLyricsWithDownloads", true)
        showsCanvas = flag("showsCanvas", true)
        gesturePlayer = flag("gesturePlayer", true)
        canvasMotion = flag("canvasMotion", true)
        vocalCut = min(max((store.object(forKey: "vocalCut") as? Double) ?? 0, 0), 1)
        stereoWidth = min(max((store.object(forKey: "stereoWidth") as? Double) ?? 0, 0), 1)
        jamName = store.string(forKey: "jamName") ?? ""
        profileSource = value("profileSource", .youTube)
        recommendationsProvider = value("recommendationsProvider", .auto)
        profileName = store.string(forKey: "profileName") ?? ""
        profilePhoto = store.data(forKey: "profilePhoto")
        liveActivities = flag("liveActivities", true)
        let saved = store.data(forKey: "equalizer").flatMap { try? JSONDecoder().decode(EqualizerSettings.self, from: $0) }
        equalizer = saved.flatMap { $0.gains.count == EqualizerSettings.frequencies.count ? $0 : nil } ?? EqualizerSettings()
        headphones = store.data(forKey: "headphones").flatMap { try? JSONDecoder().decode([String: HeadphoneProfile].self, from: $0) } ?? [:]
        headphoneSoundProfiles = store.data(forKey: "headphoneSoundProfiles").flatMap { try? JSONDecoder().decode([String: DeviceSoundProfile].self, from: $0) } ?? [:]
        headphoneAutoApply = flag("headphoneAutoApply", true)
    }
}
