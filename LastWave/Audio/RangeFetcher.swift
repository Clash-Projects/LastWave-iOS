import Foundation

extension HybridRange {
    static let largest: Int64 = 32 * 1024 * 1024
    /// Ranges come from the addon; `size` overflows on absurd ones.
    var isValid: Bool { start >= 0 && end >= start && end < Int64.max && end - start < Self.largest }
}

/// Reads byte ranges of one address, with retries.
struct RangeFetcher: Sendable {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration)
    }()

    struct Answer: Sendable {
        var data: Data
        /// Size of the whole file.
        var total: Int64?
        var mimeType: String?
    }

    let url: URL
    var headers: [String: String] = [:]
    var session = RangeFetcher.session
    /// Reads the ranges some other way than by asking `url`, which then only names the file.
    var other: (@Sendable (HybridRange) async throws -> Answer)?

    /// The answer is shorter than asked only when the file ends inside the range.
    func fetch(_ range: HybridRange) async throws -> Answer {
        guard range.isValid else { throw [UInt8].damaged }
        var attempt = 0
        while true {
            do {
                // A stalled first try must not eat the whole budget.
                return try await request(range, timeout: attempt == 0 ? 6 : 12)
            } catch {
                try Task.checkCancellation()
                let isLasting = switch error {
                case LastWaveError.http(let status): (400..<500).contains(status) && status != 408 && status != 429
                case LastWaveError.unplayable: true
                default: false
                }
                if isLasting || attempt == 3 { throw error }
                try await Task.sleep(for: .milliseconds(min(1_000, 150 << attempt)))
                attempt += 1
            }
        }
    }

    private func request(_ range: HybridRange, timeout: TimeInterval) async throws -> Answer {
        if let other { return try await other(range) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=\(range.start)-\(range.end)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LastWaveError.badResponse("The server sent no usable answer.") }

        // Some servers send a small file whole even when asked for a range.
        if http.statusCode == 200, range.start == 0, !data.isEmpty, data.count <= range.size {
            return Answer(data: data, total: Int64(data.count), mimeType: http.mimeType)
        }
        guard http.statusCode != 200 else { throw LastWaveError.unplayable("The server can't send parts of a song.") }
        guard http.statusCode == 206 else { throw LastWaveError.http(status: http.statusCode) }
        guard let match = http.value(forHTTPHeaderField: "Content-Range")?.wholeMatch(of: /bytes (\d+)-(\d+)\/(\d+|\*)/.ignoresCase()),
              Int64(match.1) == range.start, let end = Int64(match.2), end <= range.end, end - range.start == data.count - 1
        else { throw LastWaveError.badResponse("The server sent the wrong part of the song.") }
        let total = Int64(match.3)
        guard end == range.end || end + 1 == total else { throw LastWaveError.badResponse("The server sent the wrong part of the song.") }
        return Answer(data: data, total: total, mimeType: http.mimeType)
    }
}
