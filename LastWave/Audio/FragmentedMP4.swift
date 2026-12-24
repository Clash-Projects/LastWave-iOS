import Foundation

/// The few edits a fragmented MP4 needs before AVFoundation plays it well.
enum FragmentedMP4 {
    /// Zeroes the durations in the movie header. They should only cover samples outside fragments, and
    /// AVFoundation adds the fragments on top, so files that state the full length would seem twice as long.
    static func clearDurations(in header: inout [UInt8], moov: MP4Box) throws {
        guard try header.box("mvex", in: moov.content) != nil else { return }
        var clocks: [(MP4Box, Int)] = []
        if let mvhd = try header.box("mvhd", in: moov.content) { clocks.append((mvhd, 16)) }
        for trak in try header.boxes(in: moov.content) where trak.type == "trak" {
            if let tkhd = try header.box("tkhd", in: trak.content) { clocks.append((tkhd, 20)) }
            if let mdhd = try header.box("mdia", "mdhd", in: trak.content) { clocks.append((mdhd, 16)) }
        }
        for (box, offset) in clocks {
            let isLong = try header.number(at: box.content.lowerBound, bytes: 1) == 1
            try header.write(0, at: box.content.lowerBound + offset + (isLong ? 8 : 0), bytes: isLong ? 8 : 4)
        }
    }

    /// Moves absolute data offsets along when a segment sits elsewhere than in the original file.
    static func relocate(_ segment: inout [UInt8], by distance: Int64) throws {
        for moof in try segment.boxes(in: 0..<segment.count) where moof.type == "moof" {
            for traf in try segment.boxes(in: moof.content) where traf.type == "traf" {
                guard let tfhd = try segment.box("tfhd", in: traf.content), try segment.u32(at: tfhd.content.lowerBound) & 1 != 0 else { continue }
                let offset = try segment.number(at: tfhd.content.lowerBound + 8, bytes: 8)
                try segment.write(offset &+ UInt64(bitPattern: distance), at: tfhd.content.lowerBound + 8, bytes: 8)
            }
        }
    }

    /// When a fragment starts and how long it lasts, read from its first bytes.
    static func timing(of head: [UInt8], needsDuration: Bool) throws -> (start: UInt64, duration: UInt64) {
        guard let moof = try head.boxes(in: 0..<head.count, cutShort: true).first(where: { $0.type == "moof" }),
              let traf = try head.boxes(in: moof.content, cutShort: true).first(where: { $0.type == "traf" })
        else { throw [UInt8].damaged }
        let boxes = try head.boxes(in: traf.content, cutShort: true)
        guard let tfdt = boxes.first(where: { $0.type == "tfdt" }) else { throw [UInt8].damaged }
        let isLong = try head.number(at: tfdt.content.lowerBound, bytes: 1) == 1
        let start = try head.number(at: tfdt.content.lowerBound + 4, bytes: isLong ? 8 : 4)

        guard needsDuration else { return (start, 0) }

        var sampleDuration = 0
        if let tfhd = boxes.first(where: { $0.type == "tfhd" }) {
            let flags = try head.u32(at: tfhd.content.lowerBound)
            if flags & 0x8 != 0 {
                sampleDuration = try head.u32(at: tfhd.content.lowerBound + 8 + (flags & 0x1 != 0 ? 8 : 0) + (flags & 0x2 != 0 ? 4 : 0))
            }
        }
        var duration: UInt64 = 0
        for trun in boxes where trun.type == "trun" {
            let flags = try head.u32(at: trun.content.lowerBound)
            let count = try head.u32(at: trun.content.lowerBound + 4)
            guard flags & 0x100 != 0 else {
                duration &+= UInt64(count) * UInt64(sampleDuration)
                continue
            }
            let first = trun.content.lowerBound + 8 + (flags & 0x1 != 0 ? 4 : 0) + (flags & 0x4 != 0 ? 4 : 0)
            let stride = 4 * [0x100, 0x200, 0x400, 0x800].count(where: { flags & $0 != 0 })
            for index in 0..<count { duration &+= UInt64(try head.u32(at: first + index * stride)) }
        }
        return (start, duration)
    }

    /// A `sidx` box, which tells the player where each segment starts without reading them all.
    static func index(track: Int, timescale: Int, segments: [(start: UInt64, size: Int64)], end: UInt64) throws -> [UInt8] {
        guard let first = segments.first, segments.count <= Int(UInt16.max), timescale > 0 else { throw [UInt8].damaged }
        var box = [UInt8](repeating: 0, count: 40 + 12 * segments.count)
        try box.write(UInt64(box.count), at: 0, bytes: 4)
        box.replaceSubrange(4..<8, with: Array("sidx".utf8))
        box[8] = 1
        try box.write(UInt64(track), at: 12, bytes: 4)
        try box.write(UInt64(timescale), at: 16, bytes: 4)
        try box.write(first.start, at: 20, bytes: 8)
        try box.write(UInt64(segments.count), at: 38, bytes: 2)
        for (index, segment) in segments.enumerated() {
            let next = index + 1 < segments.count ? segments[index + 1].start : end
            guard next > segment.start, next - segment.start <= UInt32.max else { throw [UInt8].damaged }
            try box.write(UInt64(segment.size), at: 40 + 12 * index, bytes: 4)
            try box.write(next - segment.start, at: 44 + 12 * index, bytes: 4)
            // Every audio segment can be decoded from its first sample.
            try box.write(0x9000_0000, at: 48 + 12 * index, bytes: 4)
        }
        return box
    }
}
