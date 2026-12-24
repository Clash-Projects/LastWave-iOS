import Foundation

/// Samples that lie back to back in one fragment.
struct SampleRun: Sendable {
    /// Start of the first sample, counted from wherever the fragment's bytes were read.
    var offset: Int
    var sizes: [Int] = []
    var durations: [Int] = []
    /// Which entry of `stsd` describes them, from 1.
    var description: Int
}

/// What a fragment leaves out because the movie header already says it.
struct SampleDefaults: Sendable {
    var description = 1
    var duration = 0
    var size = 0
}

extension [UInt8] {
    func sampleDefaults(in moov: MP4Box) throws -> SampleDefaults {
        guard let trex = try box("mvex", "trex", in: moov.content) else { return SampleDefaults() }
        let start = trex.content.lowerBound
        return try SampleDefaults(description: u32(at: start + 8), duration: u32(at: start + 12), size: u32(at: start + 16))
    }

    /// Where a fragment's samples are. `fileOffset` is where these bytes start in the file; no sample may reach past `limit`.
    func sampleRuns(in traf: MP4Box, of moof: MP4Box, at fileOffset: Int64, limit: Int, defaults: SampleDefaults) throws -> [SampleRun] {
        let boxes = try boxes(in: traf.content)
        guard let tfhd = boxes.first(where: { $0.type == "tfhd" }) else { throw Self.damaged }
        let flags = try u32(at: tfhd.content.lowerBound) & 0xFF_FFFF
        var cursor = tfhd.content.lowerBound + 8
        var defaults = defaults
        var base = moof.start
        if flags & 0x1 != 0 {
            guard let absolute = Int64(exactly: try number(at: cursor, bytes: 8)), absolute >= fileOffset, absolute - fileOffset <= Int64(limit)
            else { throw Self.damaged }
            base = Int(absolute - fileOffset)
            cursor += 8
        }
        if flags & 0x2 != 0 { defaults.description = try u32(at: cursor); cursor += 4 }
        if flags & 0x8 != 0 { defaults.duration = try u32(at: cursor); cursor += 4 }
        if flags & 0x10 != 0 { defaults.size = try u32(at: cursor) }

        var position = base
        return try boxes.filter { $0.type == "trun" }.map { trun in
            let flags = try u32(at: trun.content.lowerBound) & 0xFF_FFFF
            let count = try u32(at: trun.content.lowerBound + 4)
            var cursor = trun.content.lowerBound + 8
            if flags & 0x1 != 0 {
                position = base + Int(Int32(truncatingIfNeeded: try u32(at: cursor)))
                cursor += 4
            }
            if flags & 0x4 != 0 { cursor += 4 }
            // More samples than hours of music have can only be an attack on memory.
            guard count <= 1_000_000, position >= moof.end else { throw Self.damaged }
            var run = SampleRun(offset: position, description: defaults.description)
            for _ in 0..<count {
                var duration = defaults.duration, size = defaults.size
                if flags & 0x100 != 0 { duration = try u32(at: cursor); cursor += 4 }
                if flags & 0x200 != 0 { size = try u32(at: cursor); cursor += 4 }
                if flags & 0x400 != 0 { cursor += 4 }
                if flags & 0x800 != 0 { cursor += 4 }
                guard cursor <= trun.end, size > 0, size <= limit - position else { throw Self.damaged }
                run.sizes.append(size)
                run.durations.append(duration)
                position += size
            }
            return run
        }
    }
}

/// The header of an ordinary MP4 whose sample tables point into the untouched fragments behind it.
///
/// AVFoundation loads a fragmented MP4 to its last byte before it plays, with or without an index, and adds
/// the fragments to any length the header states. An ordinary MP4 starts and seeks after reading its header.
struct PlainMP4Header {
    private let source: [UInt8]
    private let moov: MP4Box
    private let track: MP4Box
    private let trackID: Int
    private let defaults: SampleDefaults

    /// Nil when the file is not fragmented.
    init?(_ source: [UInt8], moov: MP4Box) throws {
        guard try source.box("mvex", in: moov.content) != nil else { return nil }
        let track = try source.boxes(in: moov.content).first { box in
            guard box.type == "trak", let hdlr = try source.box("mdia", "hdlr", in: box.content) else { return false }
            return try source.fourCC(at: hdlr.content.lowerBound + 8) == "soun"
        }
        guard let track, let tkhd = try source.box("tkhd", in: track.content) else { throw [UInt8].damaged }
        self.source = source
        self.moov = moov
        self.track = track
        trackID = try source.u32(at: tkhd.content.lowerBound + (source.isLong(tkhd) ? 20 : 12))
        defaults = try source.sampleDefaults(in: moov)
    }

    /// Samples of our track in a `moof` whose range has `length` bytes from the start of the `moof` on.
    func runs(in moof: [UInt8], at fileOffset: Int64, length: Int) throws -> [SampleRun] {
        guard let box = try moof.boxes(in: 0..<moof.count).first, box.type == "moof" else { throw [UInt8].damaged }
        return try moof.boxes(in: box.content).filter { $0.type == "traf" }.flatMap { traf -> [SampleRun] in
            guard let tfhd = try moof.box("tfhd", in: traf.content), try moof.u32(at: tfhd.content.lowerBound + 4) == trackID else { return [] }
            return try moof.sampleRuns(in: traf, of: box, at: fileOffset, limit: length, defaults: defaults)
        }
    }

    /// `runs` count from the first of the `payload` bytes that follow the header.
    func bytes(for runs: [SampleRun], payload: Int64) throws -> [UInt8] {
        let runs = runs.filter { !$0.sizes.isEmpty }
        guard !runs.isEmpty else { throw [UInt8].damaged }
        // The tables have the same size whatever the offsets are, so the first pass measures.
        let length = try build(runs, payload: payload, base: 0).count
        return try build(runs, payload: payload, base: length)
    }

    private func build(_ runs: [SampleRun], payload: Int64, base: Int) throws -> [UInt8] {
        guard let mvhd = try source.box("mvhd", in: moov.content), let mdhd = try source.box("mdia", "mdhd", in: track.content) else { throw [UInt8].damaged }
        let movieScale = Double(try source.u32(at: mvhd.content.lowerBound + (source.isLong(mvhd) ? 20 : 12)))
        let mediaScale = Double(try source.u32(at: mdhd.content.lowerBound + (source.isLong(mdhd) ? 20 : 12)))
        guard movieScale > 0, mediaScale > 0 else { throw [UInt8].damaged }
        let mediaLength = min(runs.reduce(0.0) { $0 + $1.durations.reduce(0.0) { $0 + Double($1) } }, Double(UInt32.max))
        let movieLength = min(mediaLength / mediaScale * movieScale, Double(UInt32.max))

        let newTrack = try replacing(track) { child in
            switch child.type {
            case "tkhd": return try stating(movieLength, at: 20, in: child)
            case "edts":
                // Without fragments a zero length would mean an empty song. Anything but the usual single entry is rare enough to drop.
                guard let elst = try source.box("elst", in: child.content), try source.u32(at: elst.content.lowerBound + 4) == 1 else { return [] }
                let skipped = try source.isLong(elst) ? source.number(at: elst.content.lowerBound + 16, bytes: 8) : source.number(at: elst.content.lowerBound + 12, bytes: 4)
                guard skipped < UInt32.max, Double(skipped) < mediaLength else { return [] }
                let kept = (mediaLength - Double(skipped)) / mediaScale * movieScale
                return Self.box("edts", try stating(min(kept, movieLength), at: 8, in: elst, longAt: 8))
            case "mdia":
                return try replacing(child) { child in
                    switch child.type {
                    case "mdhd": return try stating(mediaLength, at: 16, in: child)
                    case "minf":
                        return try replacing(child) { child in
                            guard child.type == "stbl" else { return copy(child) }
                            return try replacing(child) { $0.type == "stsd" ? copy($0) + Self.tables(for: runs, base: base) : [] }
                        }
                    default: return copy(child)
                    }
                }
            default: return copy(child)
            }
        }
        let newMoov = try replacing(moov) { child in
            switch child.type {
            case "mvhd": return try stating(movieLength, at: 16, in: child)
            case "trak": return child.start == track.start ? newTrack : []
            case "mvex": return []
            default: return copy(child)
            }
        }
        var bytes = Self.box("ftyp", Array("isom".utf8), Self.field(512), Array("isommp42".utf8))
        bytes += newMoov
        // Size 1 announces the long form, enough for any song.
        bytes += Self.field(1)
        bytes += Array("mdat".utf8)
        bytes += Self.field(Int(payload) + 16, 8)
        return bytes
    }

    private static func tables(for runs: [SampleRun], base: Int) -> [UInt8] {
        var times: [(count: Int, duration: Int)] = []
        var chunks: [(first: Int, samples: Int, description: Int)] = []
        var sizes: [UInt8] = []
        var offsets: [UInt8] = []
        for (index, run) in runs.enumerated() {
            for duration in run.durations {
                if times.last?.duration == duration { times[times.count - 1].count += 1 } else { times.append((1, duration)) }
            }
            if chunks.last?.samples != run.sizes.count || chunks.last?.description != run.description {
                chunks.append((index + 1, run.sizes.count, run.description))
            }
            for size in run.sizes { sizes += field(size) }
            offsets += field(base + run.offset, 8)
        }
        let timeRows: [UInt8] = times.flatMap { field($0.count) + field($0.duration) }
        let chunkRows: [UInt8] = chunks.flatMap { field($0.first) + field($0.samples) + field($0.description) }
        var tables = box("stts", field(0), field(times.count), timeRows)
        tables += box("stsc", field(0), field(chunks.count), chunkRows)
        tables += box("stsz", field(0), field(0), field(sizes.count / 4), sizes)
        tables += box("co64", field(0), field(runs.count), offsets)
        return tables
    }

    private static func field(_ value: Int, _ count: Int = 4) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * (count - 1 - $0))) }
    }

    private static func box(_ type: String, _ parts: [UInt8]...) -> [UInt8] {
        field(parts.reduce(8) { $0 + $1.count }) + Array(type.utf8) + parts.flatMap(\.self)
    }

    private func copy(_ box: MP4Box) -> [UInt8] { Array(source[box.start..<box.end]) }

    private func replacing(_ box: MP4Box, _ child: (MP4Box) throws -> [UInt8]) throws -> [UInt8] {
        Self.box(box.type, try source.boxes(in: box.content).flatMap(child))
    }

    /// A copy of the box with another length in it. The long form has it 8 bytes further on unless `longAt` says otherwise.
    private func stating(_ length: Double, at offset: Int, in box: MP4Box, longAt: Int? = nil) throws -> [UInt8] {
        var bytes = copy(box)
        let isLong = source.isLong(box)
        let place = box.content.lowerBound - box.start + (isLong ? longAt ?? offset + 8 : offset)
        try bytes.write(UInt64(length), at: place, bytes: isLong ? 8 : 4)
        return bytes
    }
}

private extension [UInt8] {
    /// Version 1 boxes store times in 64 bits.
    func isLong(_ box: MP4Box) -> Bool { !box.content.isEmpty && self[box.content.lowerBound] == 1 }
}

/// Finds fragments by their headers alone.
enum FragmentScanner {
    struct Fragment: Sendable {
        var offset: Int64
        var moof: [UInt8]
    }

    /// Walks from box to box, one short request per fragment.
    static func fragments(in range: HybridRange, over http: RangeFetcher) async throws -> [Fragment] {
        var found: [Fragment] = []
        var window: [UInt8] = []
        var windowStart = range.start
        /// The bytes from `position` on, at least `count` of them unless the range ends first.
        func read(_ position: Int64, _ count: Int64) async throws -> ArraySlice<UInt8> {
            let wanted = min(count, range.end - position + 1)
            if position < windowStart || position + wanted > windowStart + Int64(window.count) {
                // Holds the whole header of a usual fragment of some ten seconds.
                let length = min(max(wanted + 16, 8_192), range.end - position + 1)
                window = [UInt8](try await http.fetch(HybridRange(start: position, end: position + length - 1)).data)
                windowStart = position
            }
            guard position + wanted <= windowStart + Int64(window.count) else { throw [UInt8].damaged }
            return window[Int(position - windowStart)..<Int(position - windowStart + wanted)]
        }

        var position = range.start
        while range.end - position >= 7 {
            try Task.checkCancellation()
            let header = try await [UInt8](read(position, 16)).boxHeader(at: 0)
            let left = range.end - position + 1
            let size = header.size == 0 ? left : Int64(clamping: header.size)
            guard size >= 8, size <= left else { throw [UInt8].damaged }
            if header.type == "moof" {
                guard size <= HybridRange.largest / 2 else { throw [UInt8].damaged }
                found.append(Fragment(offset: position, moof: [UInt8](try await read(position, size))))
            }
            position += size
        }
        return found
    }

    /// Byte ranges of the fragments a `sidx` box lists; nil when it only leads to further indexes.
    static func ranges(in index: MP4Box, of bytes: [UInt8]) throws -> [HybridRange]? {
        let isLong = bytes.isLong(index)
        var cursor = index.content.lowerBound + (isLong ? 20 : 16)
        guard var start = Int64(exactly: try bytes.number(at: cursor, bytes: isLong ? 8 : 4)), start < Int64.max / 2 else { throw [UInt8].damaged }
        start += Int64(index.end)
        cursor += isLong ? 10 : 6
        let count = Int(try bytes.number(at: cursor, bytes: 2))
        guard count > 0, cursor + 2 + 12 * count <= index.end else { throw [UInt8].damaged }
        var ranges: [HybridRange] = []
        for entry in 0..<count {
            let reference = try bytes.u32(at: cursor + 2 + 12 * entry)
            guard reference >> 31 == 0 else { return nil }
            guard reference > 0 else { throw [UInt8].damaged }
            ranges.append(HybridRange(start: start, end: start + Int64(reference) - 1))
            start += Int64(reference)
        }
        return ranges
    }
}
