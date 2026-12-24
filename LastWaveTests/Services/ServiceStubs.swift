import Foundation
import Synchronization
import Testing
@testable import LastWave

/// Answers requests from a closure and remembers them.
final class ServiceStub: Sendable {
    struct Answer {
        var status = 200
        var body = "{}"
        var headers: [String: String] = [:]
    }

    private let seen = Mutex<[URLRequest]>([])
    private let answer: @Sendable (URLRequest) async throws -> Answer

    init(_ answer: @escaping @Sendable (URLRequest) async throws -> Answer) {
        self.answer = answer
    }

    var fetch: ServiceFetch {
        { [self] request in
            seen.withLock { $0.append(request) }
            let answer = try await answer(request)
            let url = try #require(request.url)
            let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)
            return (Data(answer.body.utf8), try #require(response))
        }
    }

    func requests(to path: String) -> [URLRequest] {
        seen.withLock { $0.filter { $0.url?.path.contains(path) == true } }
    }
}

func stubTrack(
    _ title: String, by artist: String, album: String? = nil, duration: TimeInterval? = nil, id: String = "abc123def45"
) -> Track {
    Track(
        id: id, title: title, artists: [ArtistRef(name: artist)], album: album.map { AlbumRef(title: $0) }, duration: duration
    )
}

func addonJSON(_ text: String) throws -> AddonJSON {
    try JSONDecoder().decode(AddonJSON.self, from: Data(text.utf8))
}

func temporaryFolder() -> URL {
    .temporaryDirectory.appending(path: "services-\(UUID().uuidString)")
}

/// Waits for background work without a fixed delay.
@MainActor
func becomesTrue(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
