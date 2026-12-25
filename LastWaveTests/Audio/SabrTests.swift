import Foundation
import Testing
@testable import LastWave

struct SabrTests {
    /// Answers as YouTube's media server does, with the segments of a made-up song.
    private actor Server {
        let song: LongSong
        let first: Data
        private(set) var requests: [URLRequest] = []

        /// `first` is sent in answer to the first request.
        init(_ song: LongSong, first: Data = Data()) {
            self.song = song
            self.first = first
        }

        func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
            requests.append(request)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            if requests.count == 1, !first.isEmpty { return (first, response) }

            let body = try Wire.fields(of: [UInt8](try #require(request.httpBody)))
            let state = try Wire.fields(of: [UInt8](try #require(body.data(1))))
            let begin = Int(song.ranges[0].start)
            let entries = try SabrSession.index(of: Array(song.bytes[..<begin]))
            let time = state.number(28) ?? 0
            let entry = try #require(entries.last { $0.start <= time })
            var answer = Data()
            // Only somebody who has nothing yet gets the head.
            if body.filter({ $0.field == 2 }).count == 1 { answer += Self.segment(1, Data(song.bytes[..<begin]), at: 0, isHead: true) }
            answer += Self.segment(2, Data(song.bytes[Int(entry.range.lowerBound)..<Int(entry.range.upperBound)]), at: Int(entry.range.lowerBound))
            return (answer, response)
        }

        private static func segment(_ id: UInt8, _ data: Data, at start: Int, isHead: Bool = false) -> Data {
            var header = Wire()
            header.add(1, Int(id))
            header.add(3, 140)
            header.add(6, start)
            header.add(8, isHead ? 1 : 0)
            let half = data.count / 2
            return SabrTests.part(20, header.data) + SabrTests.part(21, Data([id]) + data.prefix(half))
                + SabrTests.part(21, Data([id]) + data.dropFirst(half)) + SabrTests.part(22, Data([id]))
        }
    }

    private static func part(_ type: UInt8, _ content: Data) -> Data {
        // The longest way to write a size: a full first byte, then four little-endian ones.
        Data([type, 0xF0]) + (0..<4).map { UInt8(truncatingIfNeeded: content.count >> (8 * $0)) } + content
    }

    private static let song = Result { try LongSong("aac-clear", seconds: 60, hasIndex: true) }

    private func plan(_ song: LongSong) throws -> SabrPlan {
        SabrPlan(
            videoID: "AAAAAAAAAAA", url: try #require(URL(string: "https://r1.googlevideo.com/videoplayback?id=1")), configuration: Data([1, 2, 3]),
            clientNumber: 67, clientVersion: "1", userAgent: "Test", audio: .init(itag: 140, modified: 5), video: .init(itag: 160, modified: 6),
            videoHeight: 144, length: Int64(song.bytes.count), token: Data([9, 9])
        )
    }

    private func context(of request: URLRequest) throws -> [(field: Int, value: Wire.Value)] {
        let body = try Wire.fields(of: [UInt8](request.httpBody ?? Data()))
        return try Wire.fields(of: [UInt8](try #require(body.data(19))))
    }

    @Test func servesTheFileByRangeAndAsksOnceForEachSegment() async throws {
        let song = try Self.song.get()
        let server = Server(song)
        let session = SabrSession(try plan(song)) { try await server.answer($0) }
        // The end first, as after a jump.
        let last = try await session.fetch(HybridRange(start: Int64(song.bytes.count) - 10, end: Int64(song.bytes.count) + 100))
        #expect([UInt8](last.data) == Array(song.bytes.suffix(10)))
        #expect(last.total == Int64(song.bytes.count))
        #expect(await server.requests.count == 2)
        async let one = session.fetch(HybridRange(start: 0, end: Int64(song.bytes.count) - 1))
        async let two = session.fetch(HybridRange(start: 0, end: Int64(song.bytes.count) - 1))
        #expect([UInt8](try await one.data) == song.bytes)
        #expect([UInt8](try await two.data) == song.bytes)
        #expect(await server.requests.count == song.ranges.count)

        let request = try #require(await server.requests.last)
        #expect(request.url?.query()?.contains("rn=\(song.ranges.count)") == true)
        let sent = try context(of: request)
        #expect(sent.data(2) == Data([9, 9]))
    }

    @Test func followsARedirectAndSendsWhatItWasGiven() async throws {
        let song = try Self.song.get()
        var redirect = Wire()
        redirect.add(1, Data("https://r2.googlevideo.com/videoplayback?id=2".utf8))
        var policy = Wire()
        policy.add(7, Data([4, 2]))
        let server = Server(song, first: Self.part(35, policy.data) + Self.part(43, redirect.data))
        let session = SabrSession(try plan(song)) { try await server.answer($0) }
        _ = try await session.fetch(HybridRange(start: 0, end: 99))
        let request = try #require(await server.requests.last)
        #expect(request.url?.host() == "r2.googlevideo.com")
        let sent = try context(of: request)
        #expect(sent.data(3) == Data([4, 2]))
    }

    @Test func givesUpWhenYouTubeRefuses() async throws {
        let song = try Self.song.get()
        var status = Wire()
        status.add(1, 2)
        var redirect = Wire()
        redirect.add(1, Data("https://example.com/videoplayback".utf8))
        for answer in [Self.part(58, status.data), Self.part(44, Data()), Self.part(43, redirect.data), Data([20, 0xFF, 1])] {
            let server = Server(song, first: answer)
            let session = SabrSession(try plan(song)) { try await server.answer($0) }
            await #expect(throws: (any Error).self) { try await session.fetch(HybridRange(start: 0, end: 99)) }
        }
    }
}
