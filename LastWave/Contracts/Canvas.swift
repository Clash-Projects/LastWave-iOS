import Foundation

/// A short silent loop that moves in place of a cover.
struct CanvasLoop: Hashable, Sendable {
    var url: URL
    /// Made for the whole height of a phone; otherwise square, like a cover.
    var isTall: Bool
}

/// Implemented by `CanvasRepository`.
protocol CanvasProviding: Sendable {
    /// Nil when there is none or nothing answered. A downloaded song's
    /// saved loop wins, so it plays offline.
    func canvas(for track: Track) async -> CanvasLoop?
    /// Saves the song's loop beside its download, for offline play.
    /// Best-effort: no loop, or a failed fetch, leaves nothing behind.
    func downloadCanvas(for track: Track, allowsCellular: Bool) async
    /// Deletes a saved loop when its download goes.
    func removeCanvas(for trackID: Track.ID) async
}

extension CanvasProviding {
    func downloadCanvas(for track: Track, allowsCellular: Bool) async {}
    func removeCanvas(for trackID: Track.ID) async {}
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
