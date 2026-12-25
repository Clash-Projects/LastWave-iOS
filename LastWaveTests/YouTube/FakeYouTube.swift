import Foundation
import Testing
@testable import LastWave

/// Answers from fixtures and remembers what was asked.
actor FakeYouTube {
    typealias Answer = (status: Int, body: Data)

    private let answer: @Sendable (URLRequest) throws -> Answer
    private let probeStatus: @Sendable (URLRequest) -> Int
    /// Anything that is downloaded and isn't the home page.
    private let file: @Sendable (URLRequest) -> Answer
    private let hasScript: Bool
    private(set) var calls: [URLRequest] = []
    private(set) var probes: [URLRequest] = []
    var players: [String] { calls.filter { $0.url?.lastPathComponent == "player" }.map(\.clientVersion) }

    init(
        answer: @escaping @Sendable (URLRequest) throws -> Answer,
        probe: @escaping @Sendable (URLRequest) -> Int = { _ in 206 },
        file: @escaping @Sendable (URLRequest) -> Answer = { _ in (404, Data()) }, hasScript: Bool = false
    ) {
        self.hasScript = hasScript
        self.answer = answer
        self.file = file
        probeStatus = probe
    }

    nonisolated var tube: InnerTube {
        InnerTube(transport: HTTPTransport(data: { try await self.data($0) }, probe: { try await self.probe($0) }))
    }

    private func data(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        if request.httpMethod == "GET" {
            guard request.url?.host() == "music.youtube.com" else {
                let (status, body) = file(request)
                return (body, try response(request, status))
            }
            let page = #"{"INNERTUBE_API_KEY":"KEY","VISITOR_DATA":"VISITOR0123456789\u003d""# + (hasScript ? #","jsUrl":"\/s\/player\/test\/base.js"}"# : "}")
            return (Data(page.utf8), try response(request, 200))
        }
        calls.append(request)
        let (status, body) = try answer(request)
        return (body, try response(request, status))
    }

    private func probe(_ request: URLRequest) throws -> HTTPURLResponse {
        probes.append(request)
        return try response(request, probeStatus(request))
    }

    private func response(_ request: URLRequest, _ status: Int) throws -> HTTPURLResponse {
        let url = try #require(request.url)
        return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "audio/mp4"]))
    }

    /// A catalogue that serves `routes`: a continuation, a browse ID with any params, or an endpoint, each to a fixture.
    static func catalog(_ routes: [String: String]) -> YouTubeCatalog {
        let fake = FakeYouTube(answer: { request in
            let body = request.json
            let browse = body["browseId"].string.map { $0 + (body["params"].string.map { "|\($0)" } ?? "") }
            let key = body["continuation"].string ?? browse ?? request.url?.lastPathComponent ?? ""
            guard let name = routes[key] else { return (404, Data()) }
            return (200, try fixture(name))
        })
        return YouTubeCatalog(tube: fake.tube)
    }
}

private final class BundleToken {}

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle(for: BundleToken.self).url(forResource: "yt-\(name)", withExtension: "json"))
    return try Data(contentsOf: url)
}

extension URLRequest {
    var json: JSONNode { JSONNode(httpBody ?? Data()) }
    var clientVersion: String { "\(json["context", "client", "clientName"].string ?? "") \(json["context", "client", "clientVersion"].string ?? "")" }
}
