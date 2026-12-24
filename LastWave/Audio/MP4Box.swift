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

    /// Type, whole size and header size of the box at `offset`; a size of 0 means it runs to the end of what holds it.
    func boxHeader(at offset: Int) throws -> (type: String, size: UInt64, header: Int) {
        let size = try number(at: offset, bytes: 4)
        let type = try fourCC(at: offset + 4)
        guard size == 1 else { return (type, size, 8) }
        let long = try number(at: offset + 8, bytes: 8)
        guard long >= 16 else { throw Self.damaged }
        return (type, long, 16)
    }

    func boxes(in range: Range<Int>) throws -> [MP4Box] {
        guard range.lowerBound >= 0, range.upperBound <= count else { throw Self.damaged }
        var found: [MP4Box] = []
        var offset = range.lowerBound
        while range.upperBound - offset >= 8 {
            let (type, stated, header) = try boxHeader(at: offset)
            let available = UInt64(range.upperBound - offset)
            let size = stated == 0 ? available : stated
            guard size >= UInt64(header), size <= available else { throw Self.damaged }
            let end = offset + Int(size)
            found.append(MP4Box(type: type, start: offset, content: offset + header..<end))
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
