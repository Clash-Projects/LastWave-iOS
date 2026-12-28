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

/// Where the listener's name and photo come from.
enum ProfileSource: String, CaseIterable, Sendable {
    case youTube, device
}

@MainActor
@Observable
final class AppSettings {
    var appearance: AppearanceMode { didSet { store.set(appearance.rawValue, forKey: "appearance") } }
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
    var transition: SongTransition { didSet { store.set(transition.rawValue, forKey: "transition") } }
    /// In seconds.
    var crossfade: Double { didSet { store.set(crossfade, forKey: "crossfade") } }
    /// In seconds; nil lets Automix decide.
    var automixLength: Double? { didSet { store.set(automixLength, forKey: "automixLength") } }
    var matchesBeats: Bool { didSet { store.set(matchesBeats, forKey: "matchesBeats") } }
    /// How boldly Automix blends: subtle, balanced, or DJ.
    var automixIntensity: AutomixIntensity { didSet { store.set(automixIntensity.rawValue, forKey: "automixIntensity") } }
    /// Spotify-style: order the queue by tempo/key/energy so transitions land.
    var smartArrange: Bool { didSet { store.set(smartArrange, forKey: "smartArrange") } }
    var normalizeLoudness: Bool { didSet { store.set(normalizeLoudness, forKey: "normalizeLoudness") } }
    var showRomanizedLyrics: Bool { didSet { store.set(showRomanizedLyrics, forKey: "showRomanizedLyrics") } }
    var translatesLyrics: Bool { didSet { store.set(translatesLyrics, forKey: "translatesLyrics") } }
    /// A `LyricsLanguage`; empty for the language of the device.
    var lyricsLanguage: String { didSet { store.set(lyricsLanguage, forKey: "lyricsLanguage") } }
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
        wifiQuality = value("wifiQuality", .lossless)
        cellularQuality = value("cellularQuality", .high)
        downloadQuality = value("downloadQuality", .lossless)
        downloadsOnCellular = flag("downloadsOnCellular", false)
        smartCacheEnabled = flag("smartCacheEnabled", false)
        smartCacheCapMB = max(128, (store.object(forKey: "smartCacheCapMB") as? Int) ?? 2048)
        playCacheEnabled = flag("playCacheEnabled", true)
        playCacheCapMB = max(128, (store.object(forKey: "playCacheCapMB") as? Int) ?? 2048)
        autoplay = flag("autoplay", true)
        transition = value("transition", .automix)
        crossfade = min(max((store.object(forKey: "crossfade") as? Double) ?? 6, 1), 12)
        automixLength = (store.object(forKey: "automixLength") as? Double).map { min(max($0, 4), 30) }
        matchesBeats = flag("matchesBeats", true)
        automixIntensity = value("automixIntensity", .dj)
        smartArrange = flag("smartArrange", true)
        // One-time strengthening (2.0.0): Automix on, DJ intensity, for existing installs too.
        // Runs once; whatever the listener picks afterwards sticks.
        if !store.bool(forKey: "automixStrengthened") {
            store.set(true, forKey: "automixStrengthened")
            transition = .automix
            automixIntensity = .dj
            matchesBeats = true
        }
        normalizeLoudness = flag("normalizeLoudness", true)
        showRomanizedLyrics = flag("showRomanizedLyrics", true)
        translatesLyrics = flag("translatesLyrics", false)
        lyricsLanguage = store.string(forKey: "lyricsLanguage") ?? ""
        showsCanvas = flag("showsCanvas", true)
        gesturePlayer = flag("gesturePlayer", true)
        canvasMotion = flag("canvasMotion", true)
        vocalCut = min(max((store.object(forKey: "vocalCut") as? Double) ?? 0, 0), 1)
        stereoWidth = min(max((store.object(forKey: "stereoWidth") as? Double) ?? 0, 0), 1)
        jamName = store.string(forKey: "jamName") ?? ""
        profileSource = value("profileSource", .youTube)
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
