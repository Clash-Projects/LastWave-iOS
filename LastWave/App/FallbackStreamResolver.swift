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

/// A source that loses its turn after `limit`, so the fallback can play.
struct DeadlineStreamResolver: StreamResolving {
    let source: any StreamResolving
    let limit: Duration

    func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
        try await ServiceHTTP.withDeadline(limit) { [source] in
            try await source.stream(for: track, quality: quality, fresh: fresh)
        }
    }
}
