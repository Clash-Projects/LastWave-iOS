import Foundation

/// A short silent loop that moves in place of a cover.
struct CanvasLoop: Hashable, Sendable {
    var url: URL
    /// Made for the whole height of a phone; otherwise square, like a cover.
    var isTall: Bool
}

/// Implemented by `CanvasRepository`.
protocol CanvasProviding: Sendable {
    /// Nil when there is none or nothing answered.
    func canvas(for track: Track) async -> CanvasLoop?
}

struct MusicVideo: Hashable, Sendable {
    var url: URL
    var headers: [String: String] = [:]
}

/// Implemented by `MusicVideoFinder`.
protocol VideoProviding: Sendable {
    /// The song's official video, or the song itself when it is one.
    func video(for track: Track) async throws -> MusicVideo
}
