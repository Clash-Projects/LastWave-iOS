import CommonCrypto
import Foundation

/// Decrypts `cenc` (AES-128-CTR) fragmented MP4 in place. Sizes never change, so byte offsets stay valid.
struct CencDecryptor: Sendable {
    let key: [UInt8]
    let ivSize: Int
    /// Used for every sample when `ivSize` is zero, otherwise empty.
    let constantIV: [UInt8]
    /// Sample size from the movie header, for fragments that do not state one.
    let defaultSampleSize: Int

    /// Rewrites the init segment as clear media and reads how its samples are encrypted.
    init(clearing header: inout [UInt8], plan: HybridPlan) throws {
        guard let key = Self.bytes(hex: plan.key), key.count == kCCKeySizeAES128 else {
            throw LastWaveError.unplayable("The addon sent no usable key for this song.")
        }
        guard let moov = try header.box("moov", in: 0..<header.count),
              let stsd = try header.box("trak", "mdia", "minf", "stbl", "stsd", in: moov.content),
              stsd.content.count >= 8
        else { throw [UInt8].damaged }

        var ivSize: Int?
        var constantIV: [UInt8] = []
        for entry in try header.boxes(in: stsd.content.lowerBound + 8..<stsd.end) {
            let children = entry.start + 36
            guard children < entry.end, let sinf = try header.box("sinf", in: children..<entry.end) else { continue }
            if let schm = try header.box("schm", in: sinf.content),
               try header.fourCC(at: schm.content.lowerBound + 4) != "cenc" {
                throw LastWaveError.unplayable("This song uses a kind of protection the app can't open.")
            }
            guard let frma = try header.box("frma", in: sinf.content), frma.content.count >= 4,
                  let tenc = try header.box("schi", "tenc", in: sinf.content), tenc.content.count >= 24
            else { throw [UInt8].damaged }
            let format = Array(header[frma.content.lowerBound..<frma.content.lowerBound + 4])
            header.replaceSubrange(entry.start + 4..<entry.start + 8, with: format)

            let size = Int(header[tenc.content.lowerBound + 7])
            if size == 0, header[tenc.content.lowerBound + 6] != 0, tenc.content.count > 24 {
                let length = Int(try header.number(at: tenc.content.lowerBound + 24, bytes: 1))
                let start = tenc.content.lowerBound + 25
                guard length <= tenc.end - start else { throw [UInt8].damaged }
                constantIV = Array(header[start..<start + length])
            }
            ivSize = size
            header.free(sinf)
        }
        guard let ivSize, [0, 8, 16].contains(ivSize) else { throw [UInt8].damaged }
        if ivSize == 0 {
            if constantIV.isEmpty { constantIV = Self.initialisationVector(plan.constantIv) }
            guard [8, 16].contains(constantIV.count) else { throw [UInt8].damaged }
        }

        for box in try header.boxes(in: moov.content) where box.type == "pssh" { header.free(box) }
        var sampleSize = 0
        if let trex = try header.box("mvex", "trex", in: moov.content) { sampleSize = try header.u32(at: trex.content.lowerBound + 16) }

        self.key = key
        self.ivSize = ivSize
        self.constantIV = constantIV
        defaultSampleSize = sampleSize
    }

    /// `offset` is where `segment` starts in the original file.
    func decrypt(_ segment: inout [UInt8], at offset: Int64) throws {
        for moof in try segment.boxes(in: 0..<segment.count) where moof.type == "moof" {
            for box in try segment.boxes(in: moof.content) {
                if box.type == "traf" { try decrypt(track: box, of: moof, in: &segment, at: offset) }
                if box.type == "pssh" { segment.free(box) }
            }
        }
    }

    private struct Protection {
        var iv: [UInt8]
        var subsamples: [(clear: Int, encrypted: Int)] = []
    }

    private func decrypt(track: MP4Box, of moof: MP4Box, in segment: inout [UInt8], at offset: Int64) throws {
        let boxes = try segment.boxes(in: track.content)
        guard let tfhd = boxes.first(where: { $0.type == "tfhd" }) else { throw [UInt8].damaged }
        let flags = try segment.u32(at: tfhd.content.lowerBound) & 0xFF_FFFF
        var cursor = tfhd.content.lowerBound + 8
        var base = moof.start
        if flags & 0x1 != 0 {
            guard let absolute = Int64(exactly: try segment.number(at: cursor, bytes: 8)),
                  absolute >= offset, absolute - offset <= Int64(segment.count)
            else { throw [UInt8].damaged }
            base = Int(absolute - offset)
            cursor += 8
        }
        if flags & 0x2 != 0 { cursor += 4 }
        if flags & 0x8 != 0 { cursor += 4 }
        let sampleSize = try flags & 0x10 != 0 ? segment.u32(at: cursor) : defaultSampleSize

        var samples: [Protection] = []
        if let senc = boxes.first(where: { $0.type == "senc" }) {
            samples = try protections(in: senc, of: segment)
        } else if constantIV.isEmpty {
            guard !boxes.contains(where: { $0.type == "saiz" }) else { throw [UInt8].damaged }
            return
        }

        var sample = 0
        var position = base
        for run in boxes where run.type == "trun" {
            let flags = try segment.u32(at: run.content.lowerBound) & 0xFF_FFFF
            let count = try segment.u32(at: run.content.lowerBound + 4)
            var cursor = run.content.lowerBound + 8
            if flags & 0x1 != 0 {
                position = base + Int(Int32(truncatingIfNeeded: try segment.u32(at: cursor)))
                cursor += 4
            }
            if flags & 0x4 != 0 { cursor += 4 }
            for _ in 0..<count {
                if flags & 0x100 != 0 { cursor += 4 }
                var size = sampleSize
                if flags & 0x200 != 0 {
                    size = try segment.u32(at: cursor)
                    cursor += 4
                }
                if flags & 0x400 != 0 { cursor += 4 }
                if flags & 0x800 != 0 { cursor += 4 }
                guard cursor <= run.end, size > 0, position >= moof.end, size <= segment.count - position else { throw [UInt8].damaged }
                if samples.isEmpty, !constantIV.isEmpty {
                    try decrypt(Protection(iv: constantIV), in: &segment, at: position, size: size)
                } else {
                    guard samples.indices.contains(sample) else { throw [UInt8].damaged }
                    try decrypt(samples[sample], in: &segment, at: position, size: size)
                }
                position += size
                sample += 1
            }
        }
        // Left in place they would send AVFoundation looking for a DRM session.
        for box in boxes {
            let isKeyGroup = ["sbgp", "sgpd"].contains(box.type) && (try? segment.fourCC(at: box.content.lowerBound + 4)) == "seig"
            if isKeyGroup || ["senc", "saiz", "saio"].contains(box.type) { segment.free(box) }
        }
    }

    private func protections(in senc: MP4Box, of segment: [UInt8]) throws -> [Protection] {
        let hasSubsamples = try segment.u32(at: senc.content.lowerBound) & 0x2 != 0
        let count = try segment.u32(at: senc.content.lowerBound + 4)
        var cursor = senc.content.lowerBound + 8
        if ivSize == 0, !hasSubsamples { return [] }
        guard count <= senc.end - cursor else { throw [UInt8].damaged }
        return try (0..<count).map { _ in
            guard ivSize <= senc.end - cursor else { throw [UInt8].damaged }
            var protection = Protection(iv: ivSize == 0 ? constantIV : Array(segment[cursor..<cursor + ivSize]))
            cursor += ivSize
            if hasSubsamples {
                let pairs = Int(try segment.number(at: cursor, bytes: 2))
                cursor += 2
                guard pairs * 6 <= senc.end - cursor else { throw [UInt8].damaged }
                for _ in 0..<pairs {
                    protection.subsamples.append((Int(try segment.number(at: cursor, bytes: 2)), try segment.u32(at: cursor + 2)))
                    cursor += 6
                }
            }
            return protection
        }
    }

    private func decrypt(_ protection: Protection, in segment: inout [UInt8], at position: Int, size: Int) throws {
        var stream = CounterStream(key: key, iv: protection.iv)
        guard !protection.subsamples.isEmpty else {
            return try stream.apply(to: &segment, in: position..<position + size)
        }
        // One keystream runs on through every encrypted part of the sample.
        var cursor = position
        for part in protection.subsamples {
            guard part.clear + part.encrypted <= position + size - cursor else { throw [UInt8].damaged }
            cursor += part.clear
            try stream.apply(to: &segment, in: cursor..<cursor + part.encrypted)
            cursor += part.encrypted
        }
    }

    static func bytes(hex: String) -> [UInt8]? {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if digits.hasPrefix("0x") { digits.removeFirst(2) }
        digits.removeAll { $0 == "-" }
        guard digits.count.isMultiple(of: 2), digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        let nibbles = digits.compactMap(\.hexDigitValue)
        return stride(from: 0, to: nibbles.count, by: 2).map { UInt8(nibbles[$0] << 4 | nibbles[$0 + 1]) }
    }

    /// The addon contract says hex, the Android app reads base64. The lengths of the two never collide.
    private static func initialisationVector(_ text: String) -> [UInt8] {
        if let bytes = bytes(hex: text), [8, 16].contains(bytes.count) { return bytes }
        return Data(base64Encoded: text).map { [UInt8]($0) } ?? []
    }
}

/// AES-CTR keystream as CENC defines it: only the low 64 bits count, and they wrap without a carry.
struct CounterStream {
    private let key: [UInt8]
    private var counter: [UInt8]
    /// Keystream bytes already used from the current block.
    private var used = 0

    init(key: [UInt8], iv: [UInt8]) {
        self.key = key
        counter = iv + [UInt8](repeating: 0, count: 16 - iv.count)
    }

    mutating func apply(to buffer: inout [UInt8], in range: Range<Int>) throws {
        var range = range
        while !range.isEmpty {
            let low = counter[8...].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let blocks = UInt64((used + range.count + 15) / 16)
            let untilWrap = UInt64.max - low
            let length = blocks - 1 <= untilWrap ? range.count : Int(untilWrap + 1) * 16 - used
            try crypt(&buffer, in: range.lowerBound..<range.lowerBound + length)
            let end = used + length
            used = end % 16
            let next = low &+ UInt64(end / 16)
            for index in 0..<8 { counter[8 + index] = UInt8(truncatingIfNeeded: next >> UInt64(56 - 8 * index)) }
            range = range.lowerBound + length..<range.upperBound
        }
    }

    private func crypt(_ buffer: inout [UInt8], in range: Range<Int>) throws {
        var created: CCCryptorRef?
        var status = CCCryptorCreateWithMode(
            CCOperation(kCCDecrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding),
            counter, key, key.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &created
        )
        guard status == CCCryptorStatus(kCCSuccess), let cryptor = created else { throw LastWaveError.unplayable("The song could not be decrypted.") }
        defer { CCCryptorRelease(cryptor) }
        var moved = 0
        var skipped = [UInt8](repeating: 0, count: 16)
        if used > 0 { status = CCCryptorUpdate(cryptor, counter, used, &skipped, 16, &moved) }
        if status == CCCryptorStatus(kCCSuccess) {
            status = buffer.withUnsafeMutableBytes { bytes in
                let start = bytes.baseAddress?.advanced(by: range.lowerBound)
                return CCCryptorUpdate(cryptor, start, range.count, start, range.count, &moved)
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else { throw LastWaveError.unplayable("The song could not be decrypted.") }
    }
}
