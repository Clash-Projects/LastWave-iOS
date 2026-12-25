import Foundation

/// Puts YouTube's Opus into an MP4. AVFoundation decodes Opus, but can't read the WebM file it comes in.
/// The approach is Metrolist's (GPL-3.0, see UPSTREAM_NOTICES.md).
enum OpusInMP4 {
    /// The whole song has to be read before the first sample plays, so nothing long.
    static let largest: Int64 = 12 * 1024 * 1024
    private static let samplesPerSecond = 48_000

    struct OpusTrack {
        var number: UInt64
        var channels: Int
        /// Samples at the start that only warm the decoder up.
        var preSkip: Int
        var inputRate: Int
        var gain: Int
    }

    static func isWebM(_ bytes: some Collection<UInt8>) -> Bool { bytes.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) }

    static func wrap(_ webm: [UInt8]) throws -> [UInt8] {
        guard isWebM(webm) else { throw [UInt8].damaged }
        var track: OpusTrack?
        var packets: [Range<Int>] = []
        // Nanoseconds to drop from the last packet.
        var padding = 0
        try webm.elements(in: 0..<webm.count) { id, content in
            guard id == 0x1853_8067 else { return }
            try webm.elements(in: content) { id, content in
                switch id {
                case 0x1654_AE6B:
                    try webm.elements(in: content) { id, content in
                        if id == 0xAE, track == nil { track = try webm.opusTrack(in: content) }
                    }
                case 0x1F43_B675:
                    guard let track else { throw [UInt8].damaged }
                    try webm.elements(in: content) { id, content in
                        switch id {
                        case 0xA3: packets += try webm.packet(in: content, of: track.number)
                        case 0xA0:
                            try webm.elements(in: content) { id, content in
                                if id == 0xA1 { packets += try webm.packet(in: content, of: track.number) }
                                if id == 0x75A2, content.count <= 4 { padding = Int(try webm.number(at: content.lowerBound, bytes: content.count)) }
                            }
                        default: break
                        }
                    }
                default: break
                }
            }
        }
        guard let track, !packets.isEmpty else { throw [UInt8].damaged }

        var durations = try packets.map { try webm.opusSamples(in: $0) }
        let dropped = padding * samplesPerSecond / 1_000_000_000
        if dropped < durations[durations.count - 1] { durations[durations.count - 1] -= dropped }
        let decoded = durations.reduce(0, +)
        guard decoded > track.preSkip, decoded < UInt32.max else { throw [UInt8].damaged }

        // A chunk holds about a second.
        var runs: [SampleRun] = []
        var length = 0
        for start in stride(from: 0, to: packets.count, by: 50) {
            let chunk = start..<min(start + 50, packets.count)
            let sizes = packets[chunk].map(\.count)
            runs.append(SampleRun(offset: length, sizes: sizes, durations: Array(durations[chunk]), description: 1))
            length += sizes.reduce(0, +)
        }
        let measured = header(track, runs: runs, samples: packets.count, decoded: decoded, longest: durations.max() ?? 960, base: 0, payload: length)
        var file = header(track, runs: runs, samples: packets.count, decoded: decoded, longest: durations.max() ?? 960, base: measured.count, payload: length)
        file.reserveCapacity(file.count + length)
        for packet in packets { file += webm[packet] }
        return file
    }

    private static func header(_ track: OpusTrack, runs: [SampleRun], samples: Int, decoded: Int, longest: Int, base: Int, payload: Int) -> [UInt8] {
        func field(_ value: Int, _ count: Int = 4) -> [UInt8] { PlainMP4Header.field(value, count) }
        func box(_ type: String, _ parts: [UInt8]...) -> [UInt8] { PlainMP4Header.box(type, parts.flatMap(\.self)) }
        func zeros(_ count: Int) -> [UInt8] { [UInt8](repeating: 0, count: count) }
        let matrix = field(0x10000) + zeros(12) + field(0x10000) + zeros(12) + field(0x4000_0000)
        let heard = decoded - track.preSkip

        let settings = box("dOps", [0, UInt8(track.channels)], field(track.preSkip, 2), field(track.inputRate), field(track.gain, 2), [0])
        let entry = box(
            "Opus", zeros(6), field(1, 2), zeros(8), field(track.channels, 2), field(16, 2), zeros(4), field(samplesPerSecond << 16), settings
        )
        // After a jump the decoder needs 80 ms to settle.
        let roll = -((3_840 + longest - 1) / longest)
        var table = box("stsd", field(0), field(1), entry)
        table += PlainMP4Header.tables(for: runs, base: base)
        table += box("sgpd", field(1 << 24), Array("roll".utf8), field(2), field(1), field(roll, 2))
        table += box("sbgp", field(0), Array("roll".utf8), field(1), field(samples), field(1))

        let references = box("dinf", box("dref", field(0), field(1), box("url ", field(1))))
        let media = box(
            "mdia",
            box("mdhd", field(0), zeros(8), field(samplesPerSecond), field(decoded), field(0x55C4, 2), zeros(2)),
            box("hdlr", field(0), zeros(4), Array("soun".utf8), zeros(12), [0]),
            box("minf", box("smhd", zeros(8)), references, box("stbl", table))
        )
        let edit = box("edts", box("elst", field(0), field(1), field(heard), field(track.preSkip), field(0x10000)))
        let place = box(
            "tkhd", field(7), zeros(8), field(1), zeros(4), field(heard), zeros(8), zeros(4), field(0x100, 2), zeros(2), matrix, zeros(8)
        )
        let movie = box("mvhd", field(0), zeros(8), field(samplesPerSecond), field(heard), field(0x10000), field(0x100, 2), zeros(10), matrix, zeros(24), field(2))
        return box("ftyp", Array("isom".utf8), field(512), Array("isommp42".utf8)) + box("moov", movie, box("trak", place, edit, media))
            + field(payload + 8) + Array("mdat".utf8)
    }
}

private extension [UInt8] {
    /// EBML's variable-length number. IDs keep the bit that marks the length.
    func variable(at offset: Int, before end: Int, isID: Bool = false) throws -> (value: UInt64, width: Int) {
        guard offset < end, self[offset] != 0 else { throw Self.damaged }
        let width = self[offset].leadingZeroBitCount + 1
        guard width <= end - offset else { throw Self.damaged }
        let value = try number(at: offset, bytes: width)
        return (isID ? value : value & (1 << (7 * UInt64(width)) - 1), width)
    }

    func elements(in range: Range<Int>, _ visit: (_ id: UInt64, _ content: Range<Int>) throws -> Void) throws {
        var offset = range.lowerBound
        while offset < range.upperBound {
            let id = try variable(at: offset, before: range.upperBound, isID: true)
            let size = try variable(at: offset + id.width, before: range.upperBound)
            let start = offset + id.width + size.width
            // shortcut: live recordings leave cluster sizes open and are refused here; read up to the next cluster if they matter.
            let isOpen = size.value == 1 << (7 * UInt64(size.width)) - 1
            guard isOpen ? id.value == 0x1853_8067 : size.value <= UInt64(range.upperBound - start) else { throw Self.damaged }
            let end = isOpen ? range.upperBound : start + Int(size.value)
            try visit(id.value, start..<end)
            offset = end
        }
    }

    /// Nil for a track that isn't Opus in one or two channels.
    func opusTrack(in entry: Range<Int>) throws -> OpusInMP4.OpusTrack? {
        var number: UInt64 = 0
        var head: [UInt8] = []
        var isOpus = false
        try elements(in: entry) { id, content in
            switch id {
            case 0xD7: number = try self.number(at: content.lowerBound, bytes: Swift.min(content.count, 8))
            case 0x86: isOpus = self[content].elementsEqual(Array("A_OPUS".utf8))
            case 0x63A2: head = Array(self[content])
            default: break
            }
        }
        guard isOpus, number > 0, head.count == 19, head.starts(with: Array("OpusHead".utf8)), (1...2).contains(head[9]), head[18] == 0 else { return nil }
        func little(_ offset: Int, _ count: Int) -> Int { (0..<count).reduce(0) { $0 | Int(head[offset + $1]) << (8 * $1) } }
        return .init(number: number, channels: Int(head[9]), preSkip: little(10, 2), inputRate: little(12, 4), gain: little(16, 2))
    }

    /// The sound in a block, or nothing when it belongs to another track.
    func packet(in block: Range<Int>, of track: UInt64) throws -> [Range<Int>] {
        let owner = try variable(at: block.lowerBound, before: block.upperBound)
        guard owner.value == track else { return [] }
        // Two bytes of time, one of flags.
        let start = block.lowerBound + owner.width + 3
        // YouTube puts one packet in a block; several would need their sizes read first.
        guard start < block.upperBound, self[start - 1] & 0x06 == 0 else { throw Self.damaged }
        return [start..<block.upperBound]
    }

    /// Length of a packet at 48 kHz, from its first byte (RFC 6716, section 3.1).
    func opusSamples(in packet: Range<Int>) throws -> Int {
        let first = Int(self[packet.lowerBound])
        let size = first >> 3 & 3
        let frame: Int
        if first & 0x80 != 0 {
            frame = 120 << size
        } else if first & 0x60 == 0x60 {
            frame = first & 8 != 0 ? 960 : 480
        } else {
            frame = size == 3 ? 2_880 : 480 << size
        }
        var frames = [1, 2, 2, 0][first & 3]
        if frames == 0 {
            guard packet.count > 1 else { throw Self.damaged }
            frames = Int(self[packet.lowerBound + 1] & 0x3F)
        }
        guard frames > 0, frame * frames <= 5_760 else { throw Self.damaged }
        return frame * frames
    }
}
