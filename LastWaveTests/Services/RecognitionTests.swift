import Foundation
import Synchronization
import Testing
@testable import LastWave

struct RecognitionTests {
    /// Twelve plucked notes, a quarter of a second each.
    private static let notes: [Float] = {
        let pitches: [Double] = [440, 660, 990, 1_480, 2_200, 3_300, 4_950, 700, 1_200, 3_000, 500, 1_800]
        return (0..<48_000).map { index in
            let time = Double(index % 4_000) / 16_000
            return Float(0.3 * exp(-6 * time) * sin(2 * .pi * pitches[index / 4_000] * time))
        }
    }()

    /// Expected values come from a separate implementation whose fingerprints the real service recognizes.
    @Test func fingerprintHasTheExpectedPeaks() throws {
        let bytes = try #require(AudioFingerprint(Self.notes)).bytes
        func number(_ place: Int, _ count: Int = 4) -> Int { (0..<count).reduce(0) { $0 | Int(bytes[place + $1]) << (8 * $1) } }
        #expect(bytes.count == 152)
        #expect(number(0) == 0xCAFE_2580)
        #expect(number(4) == Int(AudioFingerprint.checksum(Array(bytes[8...]))))
        #expect(number(8) == bytes.count - 48)
        #expect(number(12) == 0x9411_9C00)
        #expect(number(28) == 3 << 27)
        #expect(number(40) == 48_000 + 3_840)
        #expect(number(44) == 0x7C_0000)

        var peaks: [[Int]] = []
        var place = 56
        while place < bytes.count {
            let band = number(place) - 0x6003_0040, end = place + 8 + number(place + 4)
            place += 8
            var frame = 0
            while place < end {
                if bytes[place] == 0xFF {
                    frame = number(place + 1)
                    place += 5
                }
                frame += Int(bytes[place])
                peaks.append([band, frame, number(place + 1, 2), number(place + 3, 2)])
                place += 5
            }
            place = (place + 3) / 4 * 4
        }
        let expected = [
            [0, 12, 33_326, 3_605], [0, 325, 33_484, 4_095], [1, 43, 33_126, 5_406], [1, 74, 33_353, 8_109], [1, 231, 33_220, 5_733],
            [1, 262, 33_228, 9_829], [2, 105, 33_172, 12_124], [2, 137, 33_229, 18_021], [2, 168, 33_233, 27_034], [2, 293, 33_484, 24_575],
            [3, 199, 33_230, 40_549],
        ]
        try #require(peaks.count == expected.count)
        for (peak, wanted) in zip(peaks, expected) { #expect(zip(peak, wanted).allSatisfy { abs($0 - $1) <= 1 }, "\(peak) \(wanted)") }
    }

    @Test func checksumIsTheUsualOne() { #expect(AudioFingerprint.checksum(Array("123456789".utf8)) == 0xCBF4_3926) }

    @Test func resamplingKeepsTonesAndDropsWhatWouldFoldBack() {
        func loudness(of pitch: Double) -> Float {
            let sound = (0..<48_000).map { Float(sin(2 * .pi * pitch * Double($0) / 48_000)) }
            let result = SongRecognizer.resampled(sound, from: 48_000)
            #expect(result.count == 16_000)
            return result[1_000..<15_000].map(abs).max() ?? 0
        }
        #expect(abs(loudness(of: 1_000) - 1) < 0.02)
        #expect(loudness(of: 12_000) < 0.02)
    }

    private func recognizer(_ service: ServiceStub, _ sound: [Float]) -> SongRecognizer {
        SongRecognizer(fetch: service.fetch) {
            let (chunks, continuation) = AsyncStream<[Float]>.makeStream()
            for start in stride(from: 0, to: sound.count, by: 4_000) { continuation.yield(Array(sound[start..<min(sound.count, start + 4_000)])) }
            continuation.finish()
            return Recording(rate: 16_000, chunks: chunks)
        }
    }

    @Test func asksAgainUntilTheSongIsKnown() async throws {
        let count = Mutex(0)
        let service = ServiceStub { _ in
            let attempt = count.withLock { $0 += 1; return $0 }
            guard attempt > 1 else { return .init(body: #"{"matches":[]}"#) }
            return .init(body: """
            {"track":{"title":"Get Lucky","subtitle":"Daft Punk","images":{"coverarthq":"https://example.com/a.jpg"},
            "sections":[{"type":"SONG","metadata":[{"title":"Album","text":"Random Access Memories"}]}]}}
            """)
        }
        let sound = Array(repeating: Self.notes, count: 4).flatMap(\.self)
        let song = try await recognizer(service, sound).recognize()
        #expect(song == RecognizedSong(
            title: "Get Lucky", artist: "Daft Punk", album: "Random Access Memories", artworkURL: URL(string: "https://example.com/a.jpg")
        ))
        let requests = service.requests(to: "/discovery/v5")
        #expect(requests.count == 2)
        let body = try #require(requests.first).json
        #expect(body["signature", "samplems"].int == 4_000)
        #expect(body["signature", "uri"].string?.hasPrefix("data:audio/vnd.shazam.sig;base64,gCX+yg") == true)
        // Never where the listener really is.
        #expect(body["geolocation", "latitude"].int == 45)
    }

    @Test func givesUpOnSilenceWithoutAsking() async {
        let service = ServiceStub { _ in .init(status: 404) }
        await #expect(throws: LastWaveError.self) { try await recognizer(service, [Float](repeating: 0, count: 200_000)).recognize() }
        #expect(service.requests(to: "/").isEmpty)
    }
}
