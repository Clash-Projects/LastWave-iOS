import Foundation

/// Asks each source in turn until one has the song.
struct FallbackStreamResolver: StreamResolving {
    let sources: [any StreamResolving]

    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
        var failure: any Error = LastWaveError.unplayable("This song is not available.")
        for source in sources {
            do {
                return try await source.stream(for: track, quality: quality, fresh: fresh)
            } catch let error as LastWaveError {
                failure = error
            }
        }
        throw failure
    }
}
