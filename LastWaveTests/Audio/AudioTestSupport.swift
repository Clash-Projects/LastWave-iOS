import AVFoundation
import MediaToolbox
import Synchronization
import Testing
@testable import LastWave

enum Fixture {
    private final class Mark {}
    static let key = "000102030405060708090a0b0c0d0e0f"

    static func url(_ name: String, _ kind: String = "mp4") throws -> URL {
        try #require(Bundle(for: Mark.self).url(forResource: name, withExtension: kind))
    }

    static func bytes(_ name: String, _ kind: String = "mp4") throws -> [UInt8] { [UInt8](try Data(contentsOf: url(name, kind))) }

    /// The plan an addon would send for a fixture: one range per fragment.
    static func plan(for bytes: [UInt8], at address: URL, encrypted: Bool) throws -> HybridPlan {
        let boxes = try bytes.boxes(in: 0..<bytes.count)
        let moofs = boxes.filter { $0.type == "moof" }
        let mdats = boxes.filter { $0.type == "mdat" }
        return HybridPlan(
            cdnUrl: address,
            initRange: HybridRange(start: 0, end: Int64(try #require(moofs.first).start) - 1),
            ranges: zip(moofs, mdats).map { HybridRange(start: Int64($0.start), end: Int64($1.end) - 1) },
            key: encrypted ? key : "", ivSize: 8, constantIv: "", encrypted: encrypted
        )
    }

    static func temporaryFolder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString) }

    /// Decodes a local file to interleaved 16-bit samples.
    static func samples(of url: URL) async throws -> Data {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        #expect(reader.startReading())
        var samples = Data()
        while let buffer = output.copyNextSampleBuffer() {
            if let block = buffer.dataBuffer { samples += try block.dataBytes() }
        }
        #expect(reader.status == .completed)
        return samples
    }
}

/// Answers range requests for made-up hosts from memory.
final class StubServer: URLProtocol {
    struct Site: Sendable {
        var data: Data
        var mimeType = "audio/mp4"
        var ignoresRanges = false
        /// Speed of the line, shared by all requests to every host; nil answers at once.
        var bytesPerSecond: Int?
        /// Status codes to answer first.
        var failures: [Int] = []
        var requests: [HybridRange] = []
        /// Bytes that have arrived.
        var served = 0
        var headers: [String: String] = [:]
    }

    static let sites = Mutex<[String: Site]>([:])
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return URLSession(configuration: configuration)
    }()

    static func host(_ site: Site) throws -> URL {
        let host = "\(UUID().uuidString.lowercased()).test"
        sites.withLock { $0[host] = site }
        return try #require(URL(string: "https://\(host)/song.mp4"))
    }

    static func site(_ url: URL) -> Site? { sites.withLock { $0[url.host() ?? ""] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host(),
              let match = request.value(forHTTPHeaderField: "Range")?.wholeMatch(of: /bytes=(\d+)-(\d+)/),
              let start = Int(match.1), let last = Int(match.2)
        else { return }
        let headers = request.allHTTPHeaderFields ?? [:]
        let answer: (status: Int, body: Data, site: Site)? = Self.sites.withLock { sites in
            guard var site = sites[host] else { return nil }
            site.requests.append(HybridRange(start: Int64(start), end: Int64(last)))
            site.headers = headers
            let failure = site.failures.isEmpty ? nil : site.failures.removeFirst()
            sites[host] = site
            if let failure { return (failure, Data(), site) }
            if site.ignoresRanges { return (200, site.data, site) }
            guard start < site.data.count else { return (416, Data(), site) }
            return (206, Data(site.data[start...min(last, site.data.count - 1)]), site)
        }
        guard let answer, let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": answer.site.mimeType, "Content-Length": "\(answer.body.count)",
            "Content-Range": "bytes \(start)-\(start + answer.body.count - 1)/\(answer.site.data.count)",
        ]) else { return }
        if let speed = answer.site.bytesPerSecond { Thread.sleep(forTimeInterval: Double(answer.body.count) / Double(speed)) }
        Self.sites.withLock { $0[host]?.served += answer.body.count }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

func number(_ value: Int, _ count: Int = 4) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * (count - 1 - $0))) } }
func box(_ type: String, _ parts: [UInt8]...) -> [UInt8] {
    let body = parts.flatMap { $0 }
    return number(body.count + 8) + Array(type.utf8) + body
}
func full(_ type: String, _ flags: Int, _ parts: [UInt8]...) -> [UInt8] { box(type, number(flags) + parts.flatMap { $0 }) }

/// A fragmented file as services send it: a fixture's samples over and over, in fragments of ten seconds.
struct LongSong {
    var bytes: [UInt8]
    var ranges: [HybridRange] = []
    private(set) var duration = 0.0

    init(_ fixture: String, seconds: Double = 180, hasIndex: Bool = false, statesLength: Bool = false) throws {
        let source = try Fixture.bytes(fixture)
        let boxes = try source.boxes(in: 0..<source.count)
        let moov = try #require(boxes.first { $0.type == "moov" })
        var samples: [(bytes: [UInt8], duration: Int, iv: [UInt8])] = []
        for moof in boxes where moof.type == "moof" {
            let traf = try #require(try source.box("traf", in: moof.content))
            let senc = try source.box("senc", in: traf.content)
            for run in try source.sampleRuns(in: traf, of: moof, at: 0, limit: source.count, defaults: source.sampleDefaults(in: moov)) {
                var offset = run.offset
                for (index, size) in run.sizes.enumerated() {
                    var iv: [UInt8] = []
                    if let senc {
                        let start = senc.content.lowerBound + 8 + 8 * index
                        iv = Array(source[start..<start + 8])
                    }
                    samples.append((Array(source[offset..<offset + size]), run.durations[index], iv))
                    offset += size
                }
            }
        }
        // The last one is shorter than the rest.
        samples.removeLast()

        var parts: [[UInt8]] = []
        var times: [Int] = []
        var time = 0
        var next = 0
        while Double(time) < seconds * 44_100 {
            times.append(time)
            var chosen: [(bytes: [UInt8], duration: Int, iv: [UInt8])] = []
            while time - times[times.count - 1] < 441_000 {
                chosen.append(samples[next % samples.count])
                time += samples[next % samples.count].duration
                next += 1
            }
            func moof(_ offset: Int) -> [UInt8] {
                let rows: [UInt8] = chosen.flatMap { number($0.duration) + number($0.bytes.count) }
                let trun = full("trun", 0x301, number(chosen.count), number(offset), rows)
                let senc = chosen[0].iv.isEmpty ? [] : full("senc", 0, number(chosen.count), chosen.flatMap(\.iv))
                let tfdt = box("tfdt", number(1, 1) + number(0, 3) + number(times[times.count - 1], 8))
                return box("moof", full("mfhd", 0, number(times.count)), box("traf", full("tfhd", 0x20000, number(1)), tfdt, trun, senc))
            }
            parts.append(moof(moof(0).count + 8) + box("mdat", chosen.flatMap(\.bytes)))
        }
        duration = Double(time) / 44_100

        bytes = Array(source[..<moov.end])
        if statesLength {
            let mvhd = try #require(try bytes.box("mvhd", in: moov.content)), tkhd = try #require(try bytes.box("trak", "tkhd", in: moov.content))
            let mdhd = try #require(try bytes.box("trak", "mdia", "mdhd", in: moov.content))
            try bytes.write(UInt64(duration * 1_000), at: mvhd.content.lowerBound + 16, bytes: 4)
            try bytes.write(UInt64(duration * 1_000), at: tkhd.content.lowerBound + 20, bytes: 4)
            try bytes.write(UInt64(time), at: mdhd.content.lowerBound + 16, bytes: 4)
        }
        if hasIndex {
            let rows: [UInt8] = parts.enumerated().flatMap { index, part in
                let end = index + 1 < times.count ? times[index + 1] : time
                return number(part.count) + number(end - times[index]) + number(0x9000_0000)
            }
            bytes += full("sidx", 0, number(1), number(44_100), number(0), number(0), number(parts.count), rows)
        }
        for part in parts {
            ranges.append(HybridRange(start: Int64(bytes.count), end: Int64(bytes.count + part.count) - 1))
            bytes += part
        }
    }
}

/// Counts the audible samples a tap gets from the player.
final class SoundMeter: Sendable {
    let heard = Atomic<Int>(0)

    func audioMix(for track: AVAssetTrack) throws -> AVAudioMix {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(self).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { Unmanaged<SoundMeter>.fromOpaque(MTAudioProcessingTapGetStorage($0)).release() },
            prepare: nil, unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr,
                      let first = UnsafeMutableAudioBufferListPointer(buffers).first, let samples = first.mData?.assumingMemoryBound(to: Float.self)
                else { return }
                var loud = 0
                for index in 0..<framesOut.pointee where abs(samples[index]) > 0.01 { loud += 1 }
                let meter = Unmanaged<SoundMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                meter.heard.wrappingAdd(loud, ordering: .relaxed)
            }
        )
        var tap: MTAudioProcessingTap?
        #expect(MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr)
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }
}

/// Waits for the player or a task to get somewhere.
@MainActor
func eventually(within seconds: Double = 15, _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while !condition() {
        guard ContinuousClock.now < end else { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ state >> 29
    }
}
