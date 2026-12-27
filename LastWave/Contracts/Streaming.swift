import Foundation

enum LastWaveError: LocalizedError, Equatable, Sendable {
    case invalidInput(String)
    case http(status: Int)
    case badResponse(String)
    case notFound(String)
    case unplayable(String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message), .badResponse(let message), .notFound(let message), .unplayable(let message): message
        case .http(let status): "The server answered with an error (\(status))."
        }
    }
}

enum AudioQuality: String, CaseIterable, Codable, Identifiable, Sendable {
    case low, high, lossless, hiRes, atmos
    var id: Self { self }

    var title: String {
        switch self {
        case .low: "Data Saver"
        case .high: "High"
        case .lossless: "Lossless"
        case .hiRes: "Hi-Res Lossless"
        case .atmos: "Dolby Atmos"
        }
    }

    /// The quality words addons use on the wire.
    var addonValue: String {
        switch self {
        case .low: "low"
        case .high: "high"
        case .lossless: "lossless"
        case .hiRes: "hi_res"
        case .atmos: "atmos"
        }
    }
}

struct StreamQuality: Codable, Hashable, Sendable {
    enum Codec: String, Codable, Sendable {
        case aac, alac, flac, eac3, mp3, opus, unknown
    }

    var codec: Codec
    var bitDepth: Int?
    var sampleRate: Double?
    /// Bits per second.
    var bitrate: Int?
    var isAtmos = false

    var isLossless: Bool { codec == .flac || codec == .alac }

    /// Short badge text, for example "Hi-Res Lossless".
    var badge: String {
        if isAtmos { return "Dolby Atmos" }
        if isLossless { return (bitDepth ?? 16) > 16 || (sampleRate ?? 0) > 48_000 ? "Hi-Res Lossless" : "Lossless" }
        return codec == .unknown ? "Audio" : codec.rawValue.uppercased()
    }

    /// For example "FLAC · 24-bit · 96 kHz".
    var detail: String {
        var parts = [codec == .unknown ? "Audio" : codec.rawValue.uppercased()]
        if let bitDepth { parts.append("\(bitDepth)-bit") }
        if let sampleRate { parts.append("\((sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz") }
        if !isLossless, let bitrate { parts.append("\(bitrate / 1000) kbps") }
        return parts.joined(separator: " · ")
    }
}

/// Inclusive byte range, as addons send it.
struct HybridRange: Codable, Hashable, Sendable {
    var start: Int64
    var end: Int64
    var size: Int64 { end - start + 1 }
}

/// hybrid-v1 addon answer: fMP4 byte ranges on a CDN, plus the content key when they are encrypted.
struct HybridPlan: Codable, Hashable, Sendable {
    var cdnUrl: URL
    var initRange: HybridRange
    var ranges: [HybridRange]
    /// Hex AES-128 content key; empty for clear media.
    var key: String
    var ivSize: Int
    /// Hex constant IV; empty when every sample has its own.
    var constantIv: String
    var encrypted: Bool
}

/// What YouTube's media server needs to know to send one song's sound over SABR.
struct SabrPlan: Hashable, Sendable {
    struct Format: Hashable, Sendable {
        var itag: Int
        /// Part of the format's identity.
        var modified: Int
        var tags: String?
    }

    var videoID: String
    var url: URL
    /// Opaque settings from the player's answer.
    var configuration: Data
    var clientNumber: Int
    var clientVersion: String
    var userAgent: String
    var origin: String?
    var audio: Format
    var audioTrack: String?
    /// The smallest picture, named only to turn it down.
    var video: Format
    var videoHeight: Int
    /// Size of the sound file in bytes.
    var length: Int64
    /// Proves that a real browser engine asked. Without one most clients get about twenty seconds.
    var token: Data?
}

/// A DASH presentation an addon offered: an initialization segment and the media segments after it.
struct DashPlan: Hashable, Sendable {
    var initialization: URL
    var segments: [URL]
}

enum StreamSource: Hashable, Sendable {
    case file(URL)
    /// Progressive HTTP media.
    case remote(URL, headers: [String: String])
    case hls(URL, headers: [String: String])
    case hybrid(HybridPlan)
    /// DASH segments, reassembled into one fragmented MP4 for AVFoundation.
    case dash(DashPlan)
    /// YouTube's own streaming protocol, for songs it gives no plain address for.
    case sabr(SabrPlan)
}

struct AudioStream: Hashable, Sendable {
    var source: StreamSource
    var quality: StreamQuality
    /// Shown to the user, for example "YouTube Music" or an addon's name.
    var provider: String
    var expiresAt: Date?
    /// Loudness correction to apply, in dB.
    var gain: Double?
    /// Real length in seconds. `AVPlayer` can report twice this for YouTube's audio-only MP4, so end playback here.
    var duration: TimeInterval?
}

/// Turns a track into something playable. Throws `LastWaveError.unplayable` when it has nothing.
protocol StreamResolving: Sendable {
    /// `fresh` skips caches; set after a stream URL has failed.
    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream
}

/// Fetches a hybrid plan and writes a clear, playable file. Implemented by `HybridFileWriter` in Audio.
protocol HybridFileWriting: Sendable {
    func write(_ plan: HybridPlan, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}
