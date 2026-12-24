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
}

/// Implemented by `LyricsRepository`.
protocol LyricsProviding: Sendable {
    /// Nil when no provider has lyrics; throws only when every lookup failed.
    func lyrics(for track: Track) async throws -> Lyrics?
}
