import Foundation
import Testing
@testable import LastWave

struct FallbackStreamResolverTests {
    private struct Source: StreamResolving {
        let answer: Result<String, any Error>

        func stream(for track: Track, quality: AudioQuality, fresh: Bool) async throws -> AudioStream {
            AudioStream(source: .file(URL(filePath: "/song")), quality: StreamQuality(codec: .aac), provider: try answer.get())
        }
    }

    private func provider(_ answers: Result<String, any Error>...) async throws -> String {
        try await FallbackStreamResolver(sources: answers.map(Source.init))
            .stream(for: DemoContent.tracks[0], quality: .high, fresh: false).provider
    }

    @Test func firstSourceWithTheSongWins() async throws {
        #expect(try await provider(.success("Addon"), .success("YouTube")) == "Addon")
        #expect(try await provider(.failure(LastWaveError.unplayable("No")), .success("YouTube")) == "YouTube")
    }

    @Test func reportsTheLastReason() async {
        await #expect(throws: LastWaveError.unplayable("Removed")) {
            try await provider(.failure(LastWaveError.unplayable("No")), .failure(LastWaveError.unplayable("Removed")))
        }
    }

    @Test func cancellingDoesNotAskTheNextSource() async {
        await #expect(throws: CancellationError.self) {
            try await provider(.failure(CancellationError()), .success("YouTube"))
        }
    }
}
