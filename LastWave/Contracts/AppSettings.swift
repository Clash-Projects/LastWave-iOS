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

/// Direct source: when addons (the higher-priority direct source) are
/// asked before YouTube Music, which is always the fallback.
enum DirectSourceMode: String, CaseIterable, Identifiable, Sendable {
    case off, queueOnly, always
    var id: Self { self }
    var title: String {
        switch self {
        case .off: "Off"
        case .queueOnly: "Queue only"
        case .always: "Always"
        }
    }
    var detail: String {
        switch self {
        case .off: "YouTube Music plays straight away; addons are not asked first."
        case .queueOnly: "The song you tap plays straight away; addons are asked for the next song in the queue."
        case .always: "Wait up to 12 seconds for an addon direct source, then fall back to YouTube Music."
        }
    }
}

/// A section of Home, in the order Content Preferences keeps them.
enum HomeSection: String, CaseIterable, Identifiable, Sendable {
    case speedDial, categoryChips, jumpBackIn, recents, spotify, madeForYou, topPicks, findYourMood, newReleases, topCharts, wrapped, topArtists, editorial
    var id: Self { self }
    var title: String {
        switch self {
        case .speedDial: "Speed Dial"
        case .categoryChips: "Category Chips"
        case .jumpBackIn: "Jump Back In"
        case .recents: "Recently Played"
        case .spotify: "Recommended by Spotify"
        case .madeForYou: "Made For You"
        case .topPicks: "Top Picks"
        case .findYourMood: "Find Your Mood"
        case .newReleases: "New Releases"
        case .topCharts: "Top Charts"
        case .wrapped: "Wrapped"
        case .topArtists: "Top Artists"
        case .editorial: "More to Explore"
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
    /// Font of the full lyrics panel.
    var lyricsFont: WaveFontChoice { didSet { store.set(lyricsFont.rawValue, forKey: "lyricsFont") } }
    /// Font across the app; rounded is the original LastWave look.
    var appFont: WaveFontChoice { didSet { store.set(appFont.rawValue, forKey: "appFont") } }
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
    var directSource: DirectSourceMode { didSet { store.set(directSource.rawValue, forKey: "directSource") } }
    // Content Preferences
    var homeSectionOrder: [HomeSection] { didSet { store.set(homeSectionOrder.map(\.rawValue), forKey: "homeSectionOrder") } }
    var homeHiddenSections: [HomeSection] { didSet { store.set(homeHiddenSections.map(\.rawValue), forKey: "homeHiddenSections") } }
    var showSpeedDial: Bool { didSet { store.set(showSpeedDial, forKey: "showSpeedDial") } }
    var hideCategoryChips: Bool { didSet { store.set(hideCategoryChips, forKey: "hideCategoryChips") } }
    var hideRecents: Bool { didSet { store.set(hideRecents, forKey: "hideRecents") } }
    var hideVideosFromHome: Bool { didSet { store.set(hideVideosFromHome, forKey: "hideVideosFromHome") } }
    var hideTopPicks: Bool { didSet { store.set(hideTopPicks, forKey: "hideTopPicks") } }
    var hideFindYourMood: Bool { didSet { store.set(hideFindYourMood, forKey: "hideFindYourMood") } }
    var squareVideoThumbnails: Bool { didSet { store.set(squareVideoThumbnails, forKey: "squareVideoThumbnails") } }
    // Miscellaneous
    /// A full swipe right on a song queues it to play next.
    var playNextOnSwipe: Bool { didSet { store.set(playNextOnSwipe, forKey: "playNextOnSwipe") } }
    /// Radio/autoplay never repeats a song already heard this session.
    var dontRepeatCurrentSession: Bool { didSet { store.set(dontRepeatCurrentSession, forKey: "dontRepeatCurrentSession") } }
    var hideVolumeBar: Bool { didSet { store.set(hideVolumeBar, forKey: "hideVolumeBar") } }
    var hidePlayerHandle: Bool { didSet { store.set(hidePlayerHandle, forKey: "hidePlayerHandle") } }
    /// Screen stays awake while a song is playing.
    var keepScreenOn: Bool { didSet { store.set(keepScreenOn, forKey: "keepScreenOn") } }
    /// Hides the status bar across the whole app.
    var hideStatusBar: Bool { didSet { store.set(hideStatusBar, forKey: "hideStatusBar") } }
    /// Queue shows the last 25 played songs as History.
    var showQueueHistory25: Bool { didSet { store.set(showQueueHistory25, forKey: "showQueueHistory25") } }
    /// Hides quality/cache/download status badges on songs.
    var hideSongStatus: Bool { didSet { store.set(hideSongStatus, forKey: "hideSongStatus") } }
    // Storage
    /// Local imports skip voice memos and other non-music audio.
    var filterNonMusic: Bool { didSet { store.set(filterNonMusic, forKey: "filterNonMusic") } }
    /// A Files folder is watched and new songs in it import themselves.
    var localFolderAutoSync: Bool { didSet { store.set(localFolderAutoSync, forKey: "localFolderAutoSync") } }
    /// Show the device Apple Music library in Storage.
    var appleMusicLibrary: Bool { didSet { store.set(appleMusicLibrary, forKey: "appleMusicLibrary") } }
    // Advanced (experimental)
    /// Beat-aligns Automix blends and leads the lyric line slightly so
    /// words land with the audio.
    var smartAudioAlignment: Bool { didSet { store.set(smartAudioAlignment, forKey: "smartAudioAlignment") } }
    /// Shows a Best Part button in the player.
    var bestPartButton: Bool { didSet { store.set(bestPartButton, forKey: "bestPartButton") } }
    /// Codec/provider/position strip in the player.
    var statsForNerds: Bool { didSet { store.set(statsForNerds, forKey: "statsForNerds") } }
    /// Keeps a local diagnostic log file.
    var diagnosticLog: Bool { didSet { store.set(diagnosticLog, forKey: "diagnosticLog") } }
    /// Include an app-usage summary in a shared diagnostic log.
    /// Nothing is ever sent automatically.
    var shareAppUsage: Bool { didSet { store.set(shareAppUsage, forKey: "shareAppUsage") } }
    /// Allow sharing the diagnostic log file.
    var shareDiagnosticLog: Bool { didSet { store.set(shareDiagnosticLog, forKey: "shareDiagnosticLog") } }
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
    /// Playback tempo, 0.5...2. Pitch is preserved (spectral time-stretch).
    var tempo: Double { didSet { store.set(tempo, forKey: "tempo") } }
    /// Independent pitch shift in semitones, -12...12, tempo unchanged.
    var pitchSemitones: Double { didSet { store.set(pitchSemitones, forKey: "pitchSemitones") } }
    /// Parametric EQ: up to 10 hand-placed filters, on top of the graphic EQ.
    var parametricEnabled: Bool { didSet { store.set(parametricEnabled, forKey: "parametricEnabled") } }
    var parametricFilters: [SoundFilter] {
        didSet { store.set(try? JSONEncoder().encode(parametricFilters), forKey: "parametricFilters") }
    }
    var parametricPreamp: Double { didSet { store.set(parametricPreamp, forKey: "parametricPreamp") } }
    /// When the last backup was shared to Google Drive (display only).
    var lastDriveBackup: String { didSet { store.set(lastDriveBackup, forKey: "lastDriveBackup") } }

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
        lyricsFont = value("lyricsFont", .rounded)
        appFont = value("appFont", .rounded)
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
        directSource = value("directSource", .queueOnly)
        var sectionOrder: [HomeSection] = []
        for section in (store.stringArray(forKey: "homeSectionOrder") ?? []).compactMap(HomeSection.init(rawValue:))
        where !sectionOrder.contains(section) { sectionOrder.append(section) }
        homeSectionOrder = sectionOrder + HomeSection.allCases.filter { !sectionOrder.contains($0) }
        homeHiddenSections = (store.stringArray(forKey: "homeHiddenSections") ?? []).compactMap(HomeSection.init(rawValue:))
        showSpeedDial = flag("showSpeedDial", true)
        hideCategoryChips = flag("hideCategoryChips", false)
        hideRecents = flag("hideRecents", false)
        hideVideosFromHome = flag("hideVideosFromHome", false)
        hideTopPicks = flag("hideTopPicks", false)
        hideFindYourMood = flag("hideFindYourMood", false)
        squareVideoThumbnails = flag("squareVideoThumbnails", true)
        playNextOnSwipe = flag("playNextOnSwipe", true)
        dontRepeatCurrentSession = flag("dontRepeatCurrentSession", false)
        hideVolumeBar = flag("hideVolumeBar", false)
        hidePlayerHandle = flag("hidePlayerHandle", false)
        keepScreenOn = flag("keepScreenOn", false)
        hideStatusBar = flag("hideStatusBar", false)
        showQueueHistory25 = flag("showQueueHistory25", true)
        hideSongStatus = flag("hideSongStatus", false)
        filterNonMusic = flag("filterNonMusic", true)
        localFolderAutoSync = flag("localFolderAutoSync", false)
        appleMusicLibrary = flag("appleMusicLibrary", false)
        smartAudioAlignment = flag("smartAudioAlignment", false)
        bestPartButton = flag("bestPartButton", false)
        statsForNerds = flag("statsForNerds", false)
        diagnosticLog = flag("diagnosticLog", false)
        shareAppUsage = flag("shareAppUsage", false)
        shareDiagnosticLog = flag("shareDiagnosticLog", false)
        profileName = store.string(forKey: "profileName") ?? ""
        profilePhoto = store.data(forKey: "profilePhoto")
        liveActivities = flag("liveActivities", true)
        let saved = store.data(forKey: "equalizer").flatMap { try? JSONDecoder().decode(EqualizerSettings.self, from: $0) }
        equalizer = saved.flatMap { $0.gains.count == EqualizerSettings.frequencies.count ? $0 : nil } ?? EqualizerSettings()
        headphones = store.data(forKey: "headphones").flatMap { try? JSONDecoder().decode([String: HeadphoneProfile].self, from: $0) } ?? [:]
        headphoneSoundProfiles = store.data(forKey: "headphoneSoundProfiles").flatMap { try? JSONDecoder().decode([String: DeviceSoundProfile].self, from: $0) } ?? [:]
        headphoneAutoApply = flag("headphoneAutoApply", true)
        tempo = min(max((store.object(forKey: "tempo") as? Double) ?? 1, 0.5), 2)
        pitchSemitones = min(max((store.object(forKey: "pitchSemitones") as? Double) ?? 0, -12), 12)
        parametricEnabled = flag("parametricEnabled", false)
        parametricFilters = Array((store.data(forKey: "parametricFilters").flatMap { try? JSONDecoder().decode([SoundFilter].self, from: $0) } ?? []).prefix(10))
        parametricPreamp = min(max((store.object(forKey: "parametricPreamp") as? Double) ?? 0, -12), 12)
        lastDriveBackup = store.string(forKey: "lastDriveBackup") ?? ""
    }
}
