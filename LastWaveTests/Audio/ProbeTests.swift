import AVFoundation
import Synchronization
import Testing
@testable import LastWave

private final class BundleMark {}

private final class ProbeLoader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    let bytes: Data
    let log = Mutex<[(Int, Int)]>([])
    init(_ bytes: [UInt8]) { self.bytes = Data(bytes) }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        nonisolated(unsafe) let request = loadingRequest
        Task {
            if let info = request.contentInformationRequest {
                info.contentType = AVFileType.mp4.rawValue
                info.contentLength = Int64(bytes.count)
                info.isByteRangeAccessSupported = true
            }
            if let data = request.dataRequest {
                var position = Int(data.requestedOffset)
                let end = data.requestsAllDataToEndOfResource ? bytes.count : min(bytes.count, position + data.requestedLength)
                try? await Task.sleep(for: .milliseconds(40))
                while position < end, !request.isCancelled {
                    let next = min(end, position + 32_768)
                    data.respond(with: bytes[position..<next])
                    log.withLock { $0.append((position, next)) }
                    position = next
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
            if !request.isCancelled { request.finishLoading() }
        }
        return true
    }

    var summary: String {
        log.withLock { log in
            var merged: [(Int, Int)] = []
            for (a, b) in log { if let last = merged.last, last.1 == a { merged[merged.count - 1].1 = b } else { merged.append((a, b)) } }
            let total = log.reduce(0) { $0 + $1.1 - $1.0 }
            return "requests=\(merged.count) bytes=\(total) first=\(merged.prefix(14).map { "\($0.0 / 1024)k+\(($0.1 - $0.0) / 1024)k" }.joined(separator: ","))"
        }
    }
}

private func be(_ value: Int, _ count: Int = 4) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * (count - 1 - $0))) } }

@Suite(.serialized) @MainActor struct ProbeTests {
    /// Repeats the 3 s fixture into a long file and returns it with its fragments' sizes.
    func long(_ name: String, full: Bool, sidx: Bool, mfra: Bool, mehd: Bool) throws -> [UInt8] {
        let url = try #require(Bundle(for: BundleMark.self).url(forResource: name, withExtension: "mp4"))
        let source = [UInt8](try Data(contentsOf: url))
        let top = try source.boxes(in: 0..<source.count)
        let first = try #require(top.first { $0.type == "moof" }).start
        let last = try #require(top.last { $0.type == "mdat" }).end
        var head = Array(source[..<first])
        let moov = try #require(try head.box("moov", in: 0..<head.count))
        let mdhd = try #require(try head.box("trak", "mdia", "mdhd", in: moov.content))
        let scale = try head.u32(at: mdhd.content.lowerBound + 12)
        let one = 3 * scale, repeats = 60
        if full {
            try head.write(UInt64(180_000), at: #require(try head.box("mvhd", in: moov.content)).content.lowerBound + 16, bytes: 4)
            try head.write(UInt64(180_000), at: #require(try head.box("trak", "tkhd", in: moov.content)).content.lowerBound + 20, bytes: 4)
            try head.write(UInt64(one * repeats), at: mdhd.content.lowerBound + 16, bytes: 4)
        }
        if mehd {
            let mvex = try #require(try head.box("mvex", in: moov.content))
            try head.write(UInt64(moov.end - moov.start + 16), at: moov.start, bytes: 4)
            try head.write(UInt64(mvex.end - mvex.start + 16), at: mvex.start, bytes: 4)
            let mehdBox: [UInt8] = [be(16), Array("mehd".utf8), be(0), be(180_000)].flatMap { $0 }
            head.insert(contentsOf: mehdBox, at: mvex.content.lowerBound)
        }
        var body: [UInt8] = []
        var starts: [(Int, Int)] = []
        for index in 0..<repeats {
            var part = Array(source[first..<last])
            for moof in try part.boxes(in: 0..<part.count) where moof.type == "moof" {
                let tfdt = try #require(try part.box("traf", "tfdt", in: moof.content))
                let time = Int(try part.number(at: tfdt.content.lowerBound + 4, bytes: 8)) + index * one
                try part.write(UInt64(time), at: tfdt.content.lowerBound + 4, bytes: 8)
                starts.append((body.count + moof.start, time))
            }
            body += part
        }
        if sidx {
            let fields: [[UInt8]] = [be(32 + 12 * starts.count), Array("sidx".utf8), be(0), be(1), be(scale), be(0), be(0), be(starts.count)]
            var box: [UInt8] = fields.flatMap { $0 }
            for (index, start) in starts.enumerated() {
                let next: (Int, Int) = index + 1 < starts.count ? starts[index + 1] : (body.count, one * repeats)
                box += be(next.0 - start.0)
                box += be(next.1 - start.1)
                box += be(0x9000_0000)
            }
            head += box
        }
        var tail: [UInt8] = []
        if mfra {
            var entries: [UInt8] = []
            for start in starts {
                entries += be(start.1, 8)
                entries += be(start.0 + head.count, 8)
                entries += [1, 1, 1]
            }
            let tfraFields: [[UInt8]] = [be(24 + entries.count), Array("tfra".utf8), [1, 0, 0, 0], be(1), be(0), be(starts.count), entries]
            let tfra: [UInt8] = tfraFields.flatMap { $0 }
            let size = 8 + tfra.count + 16
            let tailFields: [[UInt8]] = [be(size), Array("mfra".utf8), tfra, be(16), Array("mfro".utf8), be(0), be(size)]
            tail = tailFields.flatMap { $0 }
        }
        return head + body + tail
    }

    @Test(arguments: ["flac-clear", "aac-clear"], ["plain", "sidx", "sidx full", "full", "mfra", "mehd", "sidx mehd"])
    func probe(name: String, kind: String) async throws {
        let words = kind.split(separator: " ")
        let bytes = try long(name, full: words.contains("full"), sidx: words.contains("sidx"), mfra: words.contains("mfra"), mehd: words.contains("mehd"))
        let loader = ProbeLoader(bytes)
        let asset = AVURLAsset(url: URL(string: "lastwave-probe://media/a.mp4")!)
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "probe"))
        let clock = ContinuousClock(), begin = clock.now
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.play()
        func wait(_ condition: () -> Bool) async -> String {
            while !condition(), clock.now - begin < .seconds(12) { try? await Task.sleep(for: .milliseconds(20)) }
            return condition() ? "\(clock.now - begin)" : "never"
        }
        let ready = await wait { item.status != .unknown }
        let atReady = loader.summary
        let moving = await wait { player.currentTime().seconds > 0.05 }
        print("✔ PROBE \(name) [\(kind)] size=\(bytes.count) status=\(item.status.rawValue) ready=\(ready) \(atReady) || moving=\(moving) \(loader.summary) duration=\(item.duration.seconds) error=\(item.error.map { "\($0)" } ?? "-")")
        guard item.status == .readyToPlay, player.status == .readyToPlay else { return }
        await player.seek(to: CMTime(seconds: 150, preferredTimescale: 1000))
        try? await Task.sleep(for: .milliseconds(600))
        print("✔ PROBE \(name) [\(kind)] after seek time=\(player.currentTime().seconds) duration=\(item.duration.seconds) \(loader.summary)")
        withExtendedLifetime(loader) {}
    }

    @Test(arguments: [("flac-clear", false), ("flac-clear", true), ("aac-clear", false), ("aac-clear", true)])
    func localFile(name: String, full: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mp4")
        try Data(try long(name, full: full, sidx: true, mfra: false, mehd: false)).write(to: url)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        print("✔ PROBE file \(name) full=\(full) duration=\(duration)")
        try FileManager.default.removeItem(at: url)
    }
}
