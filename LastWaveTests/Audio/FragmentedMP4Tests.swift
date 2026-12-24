import Foundation
import Testing
@testable import LastWave

struct FragmentedMP4Tests {
    private func moov(of bytes: [UInt8]) throws -> MP4Box { try #require(try bytes.boxes(in: 0..<bytes.count).first { $0.type == "moov" }) }

    /// Every table entry must lead to the very bytes the fragment holds.
    @Test func tablesPointAtTheSamples() throws {
        let song = try LongSong("aac-clear", seconds: 30)
        let movie = try #require(try PlainMP4Header(song.bytes, moov: moov(of: song.bytes)))
        let begin = Int(try #require(song.ranges.first).start)
        var runs: [SampleRun] = []
        for range in song.ranges {
            let fragment = Array(song.bytes[Int(range.start)...Int(range.end)])
            let moof = try #require(try fragment.boxes(in: 0..<fragment.count).first)
            for var run in try movie.runs(in: Array(fragment[..<moof.end]), at: range.start, length: fragment.count) {
                run.offset += Int(range.start) - begin
                runs.append(run)
            }
        }
        #expect(runs.count == song.ranges.count)
        let header = try movie.bytes(for: runs, payload: Int64(song.bytes.count - begin))
        let file = header + song.bytes[begin...]
        let stbl = try #require(try file.box("moov", "trak", "mdia", "minf", "stbl", in: 0..<file.count))
        let co64 = try #require(try file.box("co64", in: stbl.content))
        #expect(try file.u32(at: co64.content.lowerBound + 4) == runs.count)
        for (index, range) in song.ranges.enumerated() {
            let offset = Int(try file.number(at: co64.content.lowerBound + 8 + 8 * index, bytes: 8))
            let fragment = Array(song.bytes[Int(range.start)...Int(range.end)])
            let mdat = try #require(try fragment.box("mdat", in: 0..<fragment.count))
            #expect(file[offset..<offset + 64] == fragment[mdat.content.lowerBound..<mdat.content.lowerBound + 64])
        }
    }

    @Test func indexListsTheFragments() throws {
        let song = try LongSong("flac-clear", seconds: 40, hasIndex: true)
        let sidx = try #require(try song.bytes.boxes(in: 0..<song.bytes.count).first { $0.type == "sidx" })
        #expect(try FragmentScanner.ranges(in: sidx, of: song.bytes) == song.ranges)
        var broken = song.bytes
        try broken.write(0xFFFF, at: sidx.content.lowerBound + 22, bytes: 2)
        #expect(throws: LastWaveError.self) { try FragmentScanner.ranges(in: sidx, of: broken) }
        var nested = song.bytes
        try nested.write(0x8000_0010, at: sidx.content.lowerBound + 24, bytes: 4)
        #expect(try FragmentScanner.ranges(in: sidx, of: nested) == nil)
    }

    @Test func ordinaryFilesAreLeftAlone() throws {
        let bytes = box("moov", full("mvhd", 0, [UInt8](repeating: 0, count: 96)))
        #expect(try PlainMP4Header(bytes, moov: moov(of: bytes)) == nil)
    }

    /// Any damage may throw but must never crash.
    @Test func survivesRandomDamage() throws {
        let source = try Fixture.bytes("aac-clear")
        let boxes = try source.boxes(in: 0..<source.count)
        let head = Array(source[..<(try moov(of: source).end)])
        let first = try #require(boxes.first { $0.type == "moof" })
        let moof = Array(source[first.start..<first.end])
        var random = SeededGenerator(state: 11)
        let values: [UInt8] = [0, 1, 0x7F, 0x80, 0xFF]
        for _ in 0..<1_500 {
            var damagedHead = head, damagedMoof = moof
            for _ in 0..<Int.random(in: 1...3, using: &random) {
                damagedHead[Int.random(in: 0..<head.count, using: &random)] = values[Int.random(in: 0..<values.count, using: &random)]
                damagedMoof[Int.random(in: 0..<moof.count, using: &random)] = values[Int.random(in: 0..<values.count, using: &random)]
            }
            for bytes in [head, damagedHead] {
                guard let moov = try? bytes.boxes(in: 0..<bytes.count).first(where: { $0.type == "moov" }),
                      let movie = try? PlainMP4Header(bytes, moov: moov), let runs = try? movie.runs(in: damagedMoof, at: 0, length: 1 << 30) else { continue }
                _ = try? movie.bytes(for: runs, payload: 1 << 30)
            }
        }
    }
}
