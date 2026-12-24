import Foundation

/// Position of one MP4 box inside a buffer. Every offset has been checked against the buffer.
struct MP4Box {
    let type: String
    let start: Int
    let content: Range<Int>
    var end: Int { content.upperBound }
}

/// Bounds-checked reads: these bytes come from the network, so a wrong size must throw, never trap.
extension [UInt8] {
    static var damaged: LastWaveError { .badResponse("The audio data is damaged.") }

    func number(at offset: Int, bytes count: Int) throws -> UInt64 {
        guard offset >= 0, offset <= self.count, count <= self.count - offset else { throw Self.damaged }
        return self[offset..<offset + count].reduce(0) { $0 << 8 | UInt64($1) }
    }

    func u32(at offset: Int) throws -> Int { Int(try number(at: offset, bytes: 4)) }

    func fourCC(at offset: Int) throws -> String {
        _ = try number(at: offset, bytes: 4)
        return String(decoding: self[offset..<offset + 4], as: Unicode.ASCII.self)
    }

    mutating func write(_ value: UInt64, at offset: Int, bytes count: Int) throws {
        _ = try number(at: offset, bytes: count)
        for index in 0..<count { self[offset + index] = UInt8(truncatingIfNeeded: value >> UInt64(8 * (count - 1 - index))) }
    }

    /// Turns a box into padding of the same size, so no offset in the file moves.
    mutating func free(_ box: MP4Box) { replaceSubrange(box.start + 4..<box.start + 8, with: Array("free".utf8)) }

    /// With `cutShort`, the last box may reach past the end; its content then stops there.
    func boxes(in range: Range<Int>, cutShort: Bool = false) throws -> [MP4Box] {
        guard range.lowerBound >= 0, range.upperBound <= count else { throw Self.damaged }
        var found: [MP4Box] = []
        var offset = range.lowerBound
        while range.upperBound - offset >= 8 {
            var size = try number(at: offset, bytes: 4)
            var header = 8
            if size == 1 {
                if cutShort, range.upperBound - offset < 16 { break }
                size = try number(at: offset + 8, bytes: 8)
                header = 16
            } else if size == 0 {
                size = UInt64(range.upperBound - offset)
            }
            let available = range.upperBound - offset
            guard size >= UInt64(header), cutShort || size <= UInt64(available) else { throw Self.damaged }
            let end = offset + Int(Swift.min(size, UInt64(available)))
            found.append(MP4Box(type: try fourCC(at: offset + 4), start: offset, content: offset + header..<end))
            offset = end
        }
        return found
    }

    func box(_ path: String..., in range: Range<Int>) throws -> MP4Box? {
        var range = range
        var found: MP4Box?
        for type in path {
            found = try boxes(in: range).first { $0.type == type }
            guard let found else { return nil }
            range = found.content
        }
        return found
    }
}
