import AVFoundation
import Foundation
import Testing
@testable import LastWave

struct OpusInMP4Tests {
    @Test func theWrappedFileDecodesToTheSameTone() async throws {
        let folder = Fixture.temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "song.m4a")
        try Data(try OpusInMP4.wrap(Fixture.bytes("opus", "webm"))).write(to: file)

        let length = try await AVURLAsset(url: file).load(.duration).seconds
        #expect(abs(length - 3) < 0.001)
        let bytes = [UInt8](try await Fixture.samples(of: file))
        // Two channels of 16 bits at 48 kHz.
        let left = stride(from: 0, to: bytes.count - 1, by: 4).map { Int16(truncatingIfNeeded: Int(bytes[$0]) | Int(bytes[$0 + 1]) << 8) }
        #expect(abs(left.count - 144_000) < 1_000)
        let rises = zip(left.dropFirst(24_000), left.dropFirst(24_001)).prefix(96_000).filter { $0 < 0 && $1 >= 0 }.count
        #expect(abs(rises - 880) <= 2)
    }

    @Test func damagedFilesAreRefused() throws {
        let bytes = try Fixture.bytes("opus", "webm")
        #expect(throws: (any Error).self) { try OpusInMP4.wrap([]) }
        #expect(throws: (any Error).self) { try OpusInMP4.wrap(Array(bytes.prefix(bytes.count / 2))) }
        #expect(throws: (any Error).self) { try OpusInMP4.wrap(Fixture.bytes("aac-clear")) }
        // Whatever arrives, it must not bring the app down.
        var random = SeededGenerator(state: 7)
        for _ in 0..<300 {
            var broken = bytes
            for _ in 0..<4 { broken[Int.random(in: 4..<broken.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            _ = try? OpusInMP4.wrap(broken)
        }
    }
}
