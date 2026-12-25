import Foundation

/// What the recognition service says a recording is.
struct RecognizedSong: Codable, Hashable, Sendable {
    var title: String
    var artist: String
    var album: String?
    var artworkURL: URL?
}

/// Implemented by `SongRecognizer`.
protocol SongRecognizing: Sendable {
    /// Listens for up to twelve seconds and stops as soon as the song is known.
    func recognize() async throws -> RecognizedSong
}
