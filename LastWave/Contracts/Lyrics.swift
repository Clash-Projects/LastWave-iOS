import Foundation

struct LyricWord: Codable, Hashable, Sendable {
    var text: String
    var start: TimeInterval
    var end: TimeInterval
    /// True when this piece continues the previous word, with no space between them.
    var joinsPrevious = false
}

struct LyricLine: Codable, Hashable, Identifiable, Sendable {
    enum Role: String, Codable, Sendable { case lead, duet, background }

    /// Position in the song's line list.
    var id: Int
    var text: String
    var start: TimeInterval
    var end: TimeInterval
    /// Empty when the line has no word timing.
    var words: [LyricWord] = []
    var romanized: String?
    var role: Role = .lead
}

struct Lyrics: Codable, Hashable, Sendable {
    enum Sync: String, Codable, Sendable { case none, line, word }

    var lines: [LyricLine]
    var sync: Sync
    /// Credit shown under the lyrics.
    var source: String
    /// Picked by hand for this song.
    var isChosen = false
}

/// Services that have lyrics, in the order the picker shows them.
enum LyricsSource: String, CaseIterable, Identifiable, Sendable {
    case lastWave, appleMusic, syllableSync, betterLyrics, qqMusic, kugou, netEase, lyricsPlus, unison, simpMusic, lrclib, lyricsOvh, youTubeMusic
    var id: Self { self }

    var title: String {
        switch self {
        case .lastWave: "LastWave Lyrics"
        case .appleMusic: "Apple Music"
        case .syllableSync: "Syllable Sync"
        case .betterLyrics: "BetterLyrics"
        case .qqMusic: "QQ Music"
        case .kugou: "Kugou"
        case .netEase: "NetEase"
        case .lyricsPlus: "LyricsPlus"
        case .unison: "Unison"
        case .simpMusic: "SimpMusic"
        case .lrclib: "LRCLIB"
        case .lyricsOvh: "Lyrics.ovh"
        case .youTubeMusic: "YouTube Music"
        }
    }
}

enum LyricsProviderMode: String, CaseIterable, Identifiable, Sendable {
    case auto, custom
    var id: Self { self }
    var title: String { self == .auto ? "Auto" : "Custom Order" }
}

enum LyricsStyle: String, CaseIterable, Identifiable, Sendable {
    case wave, old, halo, bounce, pulse, karaoke, spotlight
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var detail: String {
        switch self {
        case .wave: "Letters lift as they are sung"
        case .old: "Plain sweep, nothing moves"
        case .halo: "Soft glow around the sung words"
        case .bounce: "Bigger letter bounce"
        case .pulse: "The current line glows and grows"
        case .karaoke: "Hard karaoke fill, no glow"
        case .spotlight: "Other lines blur away"
        }
    }
}

/// Fonts offered for the app, the full lyrics and the lyric line.
/// All ship with iOS, so nothing is bundled or downloaded.
enum WaveFontChoice: String, CaseIterable, Identifiable, Sendable {
    case rounded, system, serif, mono, cursive, handwritten, chalkboard, marker, avenir, georgia, futura, didot
    var id: Self { self }
    var title: String {
        switch self {
        case .rounded: "Rounded"
        case .system: "System"
        case .serif: "Serif"
        case .mono: "Mono"
        case .cursive: "Cursive"
        case .handwritten: "Handwritten"
        case .chalkboard: "Chalkboard"
        case .marker: "Marker"
        case .avenir: "Avenir"
        case .georgia: "Georgia"
        case .futura: "Futura"
        case .didot: "Didot"
        }
    }
    /// PostScript name on iOS; nil for the system designs.
    var fontName: String? {
        switch self {
        case .rounded, .system, .serif, .mono: nil
        case .cursive: "SnellRoundhand-Bold"
        case .handwritten: "BradleyHandITCTT-Bold"
        case .chalkboard: "ChalkboardSE-Bold"
        case .marker: "MarkerFelt-Wide"
        case .avenir: "AvenirNext-DemiBold"
        case .georgia: "Georgia-Bold"
        case .futura: "Futura-Bold"
        case .didot: "Didot-Bold"
        }
    }
}

enum LyricsAlignment: String, CaseIterable, Identifiable, Sendable {
    case auto, center
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// The lyric line's font: every `WaveFontChoice`, cursive by default.
typealias MiniLyricFont = WaveFontChoice

/// Provider choice as the repository needs it, read without touching the
/// main-actor settings object. Auto prioritises LastWave, then looks for
/// word timing; Custom asks enabled providers strictly in the saved order.
struct LyricsPreferences: Equatable, Sendable {
    var mode: LyricsProviderMode = .auto
    var order: [LyricsSource] = LyricsSource.allCases
    var disabled: Set<LyricsSource> = []
    /// The live app may ask YouTube Music last in Auto; tests and other
    /// callers opt in explicitly so a stubbed fetch stays hermetic.
    var includeYouTubeInAuto = false

    static let auto = LyricsPreferences()
    static let autoOrder: [LyricsSource] = [
        .lastWave, .appleMusic, .syllableSync, .betterLyrics, .lyricsPlus,
        .unison, .simpMusic, .qqMusic, .kugou, .netEase, .lrclib, .lyricsOvh, .youTubeMusic,
    ]

    var resolvedOrder: [LyricsSource] {
        mode == .auto ? Self.autoOrder : order.filter { !disabled.contains($0) }
    }

    var fingerprint: String {
        mode.rawValue + "|" + order.map(\.rawValue).joined(separator: ",")
            + "|" + order.filter { disabled.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    static func current(store: UserDefaults = .standard) -> LyricsPreferences {
        func sources(_ key: String) -> [LyricsSource] {
            var seen: Set<LyricsSource> = []
            return (store.stringArray(forKey: key) ?? []).compactMap(LyricsSource.init(rawValue:))
                .filter { seen.insert($0).inserted }
        }
        var order = sources("lyricsProviderOrder")
        order += LyricsSource.allCases.filter { !order.contains($0) }
        return LyricsPreferences(
            mode: store.string(forKey: "lyricsProviderMode").flatMap(LyricsProviderMode.init(rawValue:)) ?? .auto,
            order: order,
            disabled: Set(sources("lyricsDisabledProviders")),
            includeYouTubeInAuto: true
        )
    }
}

/// A language lyrics can be translated to, by Google's code for it.
struct LyricsLanguage: Identifiable, Sendable {
    var id: String
    var name: String

    /// By name, in the user's language.
    static let all: [LyricsLanguage] = """
    af sq am ar hy as az eu be bn bs bg ca zh-CN zh-TW hr cs da nl en et tl fi fr gl ka de el gu ht ha iw hi hu is id ga it ja jw kn kk km \
    ko ku ky lo la lv lt lb mk mai mg ms ml mt mr mn my ne no or ps fa pl pt pa ro ru sa gd sr sd si sk sl so es su sw sv tg ta tt te th \
    tr tk uk ur ug uz vi cy xh yi yo zu
    """.split(separator: " ").compactMap { code in
        let known = ["zh-CN": "zh-Hans", "zh-TW": "zh-Hant", "iw": "he", "jw": "jv", "tl": "fil"][String(code)] ?? String(code)
        return Locale.current.localizedString(forIdentifier: known).map { LyricsLanguage(id: String(code), name: $0) }
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    /// `choice`, or the language of the device when it is empty.
    static func target(_ choice: String, device: String = Locale.preferredLanguages.first ?? "en") -> String {
        guard choice.isEmpty else { return choice }
        let language = Locale.Language(identifier: device)
        let code = language.languageCode?.identifier ?? "en"
        if code == "zh" { return language.maximalIdentifier.contains("Hant") ? "zh-TW" : "zh-CN" }
        return ["he": "iw", "jv": "jw", "fil": "tl", "nb": "no", "nn": "no"][code] ?? code
    }
}

/// Implemented by `LyricsRepository`.
protocol LyricsProviding: Sendable {
    /// Nil when no provider has lyrics; throws only when every lookup failed.
    func lyrics(for track: Track) async throws -> Lyrics?
    /// What one source has, nil when it doesn't know the song.
    func lyrics(for track: Track, from source: LyricsSource) async throws -> Lyrics?
    /// Keeps these lyrics for the song; nil returns to the automatic choice.
    func choose(_ lyrics: Lyrics?, for track: Track) async
    /// Lines that read differently in `language`. Throws `LastWaveError.notFound` when the song is in that language.
    func translate(_ lines: [LyricLine], to language: String) async throws -> [LyricLine.ID: String]
    /// How lines in other scripts sound, unless the lyrics came with that.
    func romanize(_ lines: [LyricLine]) async throws -> [LyricLine.ID: String]
}
