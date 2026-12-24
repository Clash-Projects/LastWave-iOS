import AVFoundation
import Synchronization
import Testing
@testable import LastWave

enum Fixture {
    private final class Mark {}
    static let key = "000102030405060708090a0b0c0d0e0f"

    static func url(_ name: String) throws -> URL {
        try #require(Bundle(for: Mark.self).url(forResource: name, withExtension: "mp4"))
    }

    static func bytes(_ name: String) throws -> [UInt8] { [UInt8](try Data(contentsOf: url(name))) }

    /// The plan an addon would send for a fixture: one range per fragment.
    static func plan(for bytes: [UInt8], at address: URL, encrypted: Bool) throws -> HybridPlan {
        let boxes = try bytes.boxes(in: 0..<bytes.count)
        let moofs = boxes.filter { $0.type == "moof" }
        let mdats = boxes.filter { $0.type == "mdat" }
        return HybridPlan(
            cdnUrl: address,
            initRange: HybridRange(start: 0, end: Int64(try #require(moofs.first).start) - 1),
            ranges: zip(moofs, mdats).map { HybridRange(start: Int64($0.start), end: Int64($1.end) - 1) },
            key: encrypted ? key : "", ivSize: 8, constantIv: "", encrypted: encrypted
        )
    }

    static func temporaryFolder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString) }

    /// Decodes a local file to interleaved 16-bit samples.
    static func samples(of url: URL) async throws -> Data {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        #expect(reader.startReading())
        var samples = Data()
        while let buffer = output.copyNextSampleBuffer() {
            if let block = buffer.dataBuffer { samples += try block.dataBytes() }
        }
        #expect(reader.status == .completed)
        return samples
    }
}

/// Answers range requests for made-up hosts from memory.
final class StubServer: URLProtocol {
    struct Site: Sendable {
        var data: Data
        var mimeType = "audio/mp4"
        var ignoresRanges = false
        /// Status codes to answer first.
        var failures: [Int] = []
        var requests: [HybridRange] = []
        var headers: [String: String] = [:]
    }

    static let sites = Mutex<[String: Site]>([:])
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return URLSession(configuration: configuration)
    }()

    static func host(_ site: Site) throws -> URL {
        let host = "\(UUID().uuidString.lowercased()).test"
        sites.withLock { $0[host] = site }
        return try #require(URL(string: "https://\(host)/song.mp4"))
    }

    static func site(_ url: URL) -> Site? { sites.withLock { $0[url.host() ?? ""] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host(),
              let match = request.value(forHTTPHeaderField: "Range")?.wholeMatch(of: /bytes=(\d+)-(\d+)/),
              let start = Int(match.1), let last = Int(match.2)
        else { return }
        let headers = request.allHTTPHeaderFields ?? [:]
        let answer: (status: Int, body: Data, site: Site)? = Self.sites.withLock { sites in
            guard var site = sites[host] else { return nil }
            site.requests.append(HybridRange(start: Int64(start), end: Int64(last)))
            site.headers = headers
            let failure = site.failures.isEmpty ? nil : site.failures.removeFirst()
            sites[host] = site
            if let failure { return (failure, Data(), site) }
            if site.ignoresRanges { return (200, site.data, site) }
            guard start < site.data.count else { return (416, Data(), site) }
            return (206, Data(site.data[start...min(last, site.data.count - 1)]), site)
        }
        guard let answer, let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": answer.site.mimeType, "Content-Length": "\(answer.body.count)",
            "Content-Range": "bytes \(start)-\(start + answer.body.count - 1)/\(answer.site.data.count)",
        ]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Waits for the player or a task to get somewhere.
@MainActor
func eventually(within seconds: Double = 15, _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while !condition() {
        guard ContinuousClock.now < end else { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ state >> 29
    }
}
