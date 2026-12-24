import CommonCrypto
import Foundation
import Testing
@testable import LastWave

private let testKey: [UInt8] = Array(0..<16)
private let sampleIV: [UInt8] = Array(16..<32)

private func number(_ value: Int, _ count: Int = 4) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * (count - 1 - $0))) } }
private func box(_ type: String, _ parts: [UInt8]...) -> [UInt8] {
    let body = parts.flatMap { $0 }
    return number(body.count + 8) + Array(type.utf8) + body
}
private func full(_ type: String, _ flags: Int, _ parts: [UInt8]...) -> [UInt8] { box(type, number(flags) + parts.flatMap { $0 }) }

private func makeHeader(ivSize: Int, scheme: String = "cenc", constantIV: [UInt8] = [], defaultSize: Int = 0) -> [UInt8] {
    let ending: [UInt8] = constantIV.isEmpty ? [] : [UInt8(constantIV.count)] + constantIV
    let tenc = full("tenc", 0, [0, 0, 1, UInt8(ivSize)], sampleIV, ending)
    let sinf = box("sinf", box("frma", Array("fLaC".utf8)), full("schm", 0, Array(scheme.utf8), number(0x10000)), box("schi", tenc))
    let stsd = full("stsd", 0, number(1), box("enca", [UInt8](repeating: 0, count: 28), sinf))
    let trex = full("trex", 0, number(1), number(1), number(0), number(defaultSize), number(0))
    let trak = box("trak", box("mdia", box("minf", box("stbl", stsd))))
    return box("moov", trak, box("mvex", trex), box("pssh", [1, 2, 3, 4]))
}

private func makePlan(key: String = Fixture.key, constantIV: String = "") throws -> HybridPlan {
    HybridPlan(cdnUrl: try #require(URL(string: "https://cdn.test")), initRange: HybridRange(start: 0, end: 0), ranges: [],
               key: key, ivSize: 16, constantIv: constantIV, encrypted: true)
}

/// One fragment; `base` writes an absolute data offset into tfhd.
private func makeSegment(_ payload: [UInt8], sizes: [Int], senc: [UInt8]?, base: Int? = nil, statesSizes: Bool = true) -> [UInt8] {
    func moof(_ offset: Int) -> [UInt8] {
        let absolute: [UInt8] = base.map { number($0, 8) } ?? []
        let tfhd = full("tfhd", base == nil ? 0x20000 : 1, number(1), absolute)
        let list: [UInt8] = statesSizes ? sizes.flatMap { number($0) } : []
        let trun = full("trun", statesSizes ? 0x201 : 0x1, number(sizes.count), number(offset), list)
        return box("moof", full("mfhd", 0, number(1)), box("traf", tfhd, trun, senc ?? []))
    }
    return moof(moof(0).count + 8) + box("mdat", payload)
}

/// AES-CTR done the slow way, block by block, to check against.
private func keystream(iv: [UInt8], count: Int) -> [UInt8] {
    var stream: [UInt8] = []
    var low = iv[8...].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    while stream.count < count {
        let block = Array(iv[..<8]) + (0..<8).map { UInt8(truncatingIfNeeded: low >> UInt64(56 - 8 * $0)) }
        var out = [UInt8](repeating: 0, count: 16)
        var moved = 0
        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode), testKey, 16, nil, block, 16, &out, 16, &moved)
        stream += out
        low &+= 1
    }
    return Array(stream.prefix(count))
}
private func xor(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] { zip(a, b).map { $0 ^ $1 } }
private func payload(of segment: [UInt8]) throws -> [UInt8] {
    Array(segment[try #require(try segment.box("mdat", in: 0..<segment.count)).content])
}

struct CencTests {
    @Test func headerBecomesClearWithoutMoving() throws {
        var bytes = makeHeader(ivSize: 16)
        let size = bytes.count
        let decryptor = try CencDecryptor(clearing: &bytes, plan: makePlan())
        #expect(decryptor.ivSize == 16)
        #expect(bytes.count == size)
        let stsd = try #require(try bytes.box("moov", "trak", "mdia", "minf", "stbl", "stsd", in: 0..<size))
        let entry = try #require(try bytes.boxes(in: stsd.content.lowerBound + 8..<stsd.end).first)
        #expect(entry.type == "fLaC")
        #expect(try bytes.box("sinf", in: entry.start + 36..<entry.end) == nil)
        #expect(try bytes.box("moov", "pssh", in: 0..<size) == nil)
    }

    @Test(arguments: [("", "cenc", 16), ("abcd", "cenc", 16), (Fixture.key, "cbcs", 16), (Fixture.key, "cenc", 0), (Fixture.key, "cenc", 7)])
    func refusesWhatItCannotOpen(key: String, scheme: String, ivSize: Int) throws {
        let plan = try makePlan(key: key)
        #expect(throws: LastWaveError.self) {
            var bytes = makeHeader(ivSize: ivSize, scheme: scheme)
            _ = try CencDecryptor(clearing: &bytes, plan: plan)
        }
    }

    @Test func decryptsSamplesWithTheirOwnIVs() throws {
        let plain = (0..<100).map { UInt8($0 * 2 + 3) }
        let ivs: [[UInt8]] = [number(1, 8), number(2, 8)]
        let first = xor(Array(plain[..<37]), keystream(iv: ivs[0] + number(0, 8), count: 37))
        let second = xor(Array(plain[37...]), keystream(iv: ivs[1] + number(0, 8), count: 63))
        for base in [nil, 5_000] {
            var bytes = makeSegment(first + second, sizes: [37, 63], senc: full("senc", 0, number(2), ivs[0], ivs[1]), base: base)
            var head = makeHeader(ivSize: 8)
            try CencDecryptor(clearing: &head, plan: makePlan()).decrypt(&bytes, at: 5_000)
            #expect(try payload(of: bytes) == plain)
            #expect(try bytes.box("moof", "traf", "senc", in: 0..<bytes.count) == nil)
        }
    }

    @Test func subsamplesShareOneKeystream() throws {
        // Clear 5, encrypted 20, clear 3, encrypted 30: the second part starts in the middle of a block.
        let plain = (0..<58).map { UInt8($0) }
        let stream = keystream(iv: sampleIV, count: 50)
        var secret = plain
        for index in 0..<20 { secret[5 + index] ^= stream[index] }
        for index in 0..<30 { secret[28 + index] ^= stream[20 + index] }
        let senc = full("senc", 2, number(1), sampleIV, number(2, 2), number(5, 2), number(20), number(3, 2), number(30))
        var bytes = makeSegment(secret, sizes: [58], senc: senc)
        var head = makeHeader(ivSize: 16)
        try CencDecryptor(clearing: &head, plan: makePlan()).decrypt(&bytes, at: 0)
        #expect(try payload(of: bytes) == plain)
    }

    @Test(arguments: ["", "EBESExQVFhcYGRobHB0eHw==", "101112131415161718191a1b1c1d1e1f"])
    func constantIVAndDefaultSampleSize(planIV: String) throws {
        let plain = (0..<64).map { UInt8($0) }
        let stream = keystream(iv: sampleIV, count: 32)
        let secret = xor(Array(plain[..<32]), stream) + xor(Array(plain[32...]), stream)
        var head = makeHeader(ivSize: 0, constantIV: planIV.isEmpty ? sampleIV : [], defaultSize: 32)
        var bytes = makeSegment(secret, sizes: [32, 32], senc: nil, statesSizes: false)
        try CencDecryptor(clearing: &head, plan: makePlan(constantIV: planIV)).decrypt(&bytes, at: 0)
        #expect(try payload(of: bytes) == plain)
    }

    @Test func counterWrapsWithoutTouchingTheUpperHalf() throws {
        let iv = Array(sampleIV[..<8]) + [UInt8](repeating: 0xFF, count: 7) + [0xFE]
        var buffer = [UInt8](repeating: 0, count: 100)
        var stream = CounterStream(key: testKey, iv: iv)
        try stream.apply(to: &buffer, in: 0..<20)
        try stream.apply(to: &buffer, in: 20..<100)
        #expect(buffer == keystream(iv: iv, count: 100))
    }

    @Test func matchesThePublishedCounterModeVector() throws {
        // NIST SP 800-38A, F.5.1.
        let key = try #require(CencDecryptor.bytes(hex: "2b7e151628aed2a6abf7158809cf4f3c"))
        let iv = try #require(CencDecryptor.bytes(hex: "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"))
        var buffer = try #require(CencDecryptor.bytes(hex: "874d6191b620e3261bef6864990db6ce"))
        var stream = CounterStream(key: key, iv: iv)
        try stream.apply(to: &buffer, in: 0..<16)
        #expect(buffer == CencDecryptor.bytes(hex: "6bc1bee22e409f96e93d7e117393172a"))
    }

    @Test func wrongSizesThrow() throws {
        var head = makeHeader(ivSize: 8)
        let decryptor = try CencDecryptor(clearing: &head, plan: makePlan())
        let senc = full("senc", 0, number(1), number(1, 8))
        let bad: [[UInt8]] = [
            makeSegment([1, 2, 3], sizes: [4], senc: senc),
            makeSegment([1, 2, 3], sizes: [1, 2], senc: senc),
            makeSegment([1, 2, 3], sizes: [3], senc: full("senc", 0, number(0x7FFF_FFFF), number(1, 8))),
            makeSegment([1, 2, 3], sizes: [3], senc: full("senc", 2, number(1), number(1, 8), number(1, 2), number(9, 2), number(9))),
            makeSegment([1, 2, 3], sizes: [3], senc: senc, base: 1 << 62),
            number(4) + Array("moof".utf8),
            number(1) + Array("moof".utf8) + number(-1, 8),
            Array(makeSegment([1, 2, 3], sizes: [3], senc: senc).dropLast()),
        ]
        for (index, segment) in bad.enumerated() {
            #expect(throws: (any Error).self, "case \(index)") {
                var bytes = segment
                try decryptor.decrypt(&bytes, at: 0)
            }
        }
    }

    /// Any damage may throw but must never crash.
    @Test func survivesRandomDamage() throws {
        var random = SeededGenerator(state: 42)
        let head = makeHeader(ivSize: 8, defaultSize: 3)
        let senc = full("senc", 2, number(1), number(1, 8), number(1, 2), number(1, 2), number(2))
        let body = makeSegment([1, 2, 3], sizes: [3], senc: senc, base: 0)
        let plan = try makePlan()
        var goodHead = head
        let decryptor = try CencDecryptor(clearing: &goodHead, plan: plan)
        let values: [UInt8] = [0, 1, 0x7F, 0x80, 0xFF]
        for _ in 0..<4_000 {
            var damagedHead = head, damagedBody = body
            for _ in 0..<Int.random(in: 1...3, using: &random) {
                damagedHead[Int.random(in: 0..<head.count, using: &random)] = values[Int.random(in: 0..<values.count, using: &random)]
                damagedBody[Int.random(in: 0..<body.count, using: &random)] = values[Int.random(in: 0..<values.count, using: &random)]
            }
            _ = try? CencDecryptor(clearing: &damagedHead, plan: plan)
            try? decryptor.decrypt(&damagedBody, at: 0)
        }
    }
}
