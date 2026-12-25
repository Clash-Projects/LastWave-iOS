import AVFoundation
import Foundation
import Testing
@testable import LastWave

private let address = ProcessInfo.processInfo.environment["ADDON_ADDRESS"] ?? ""

/// Every quality from a real addon, all the way to sound. Its address holds a personal key, so no test may print an address.
@Suite(.enabled(if: !address.isEmpty), .serialized, .timeLimit(.minutes(4))) @MainActor
struct LiveAddonTests {
    @Test(arguments: AudioQuality.allCases)
    func everyQualityPlays(quality: AudioQuality) async {
        do {
            let store = AddonStore(
                storage: SecretStorage(load: { nil }, save: { _ in }), secret: ProcessInfo.processInfo.environment["ADDON_SECRET"]
            )
            try await store.install(from: address)
            let resolver = AddonStreamResolver(store: store)
            // All three exist in every quality, but the addon's hi-res key for the last one lacks a byte: there the CD version has to play.
            for words in ["the weeknd blinding lights", "arijit singh kesariya", "ed sheeran shape of you"] {
                guard let track = try await YouTubeCatalog().search(words, scope: .songs).tracks.first else { continue }
                let begin = ContinuousClock.now
                let stream: AudioStream
                do {
                    stream = try await resolver.stream(for: track, quality: quality, fresh: true)
                } catch {
                    print("LIVE addon \(quality), \(track.title): \(hidingAddresses(in: "\(error)"))")
                    Issue.record("\(track.title) was not found in \(quality)")
                    continue
                }
                let found = begin.duration(to: .now), claim = stream.quality
                let (asset, loader) = PreparedSong.asset(for: stream.source)
                let format = try await asset.loadTracks(withMediaType: .audio).first?.load(.formatDescriptions).first?.audioStreamBasicDescription
                withExtendedLifetime(loader) {}
                let code = format.map { value in String(decoding: (0..<4).map { UInt8(truncatingIfNeeded: value.mFormatID >> (24 - 8 * $0)) }, as: UTF8.self) }
                print("LIVE addon \(quality), \(track.title): \(claim.badge), \(claim.detail), \((claim.bitrate ?? 0) / 1_000) kbps, found in \(found)")
                print("LIVE addon   the file: \(code ?? "unreadable"), \(format?.mSampleRate ?? 0) Hz, flags \(format?.mFormatFlags ?? 0)")
                let isRight = switch quality {
                case .atmos: claim.isAtmos
                case .hiRes: claim.isLossless && (claim.bitDepth == 24 || words.contains("shape of you"))
                case .lossless: claim.isLossless && claim.bitDepth == 16
                case .high: !claim.isLossless && (claim.bitrate ?? 0) > 160_000
                case .low: !claim.isLossless && (1...160_000).contains(claim.bitrate ?? 0)
                }
                #expect(isRight, "\(track.title), asked for \(quality)")
                try await listen(to: stream.source, canTap: !claim.isAtmos)
            }
        } catch {
            Issue.record("\(hidingAddresses(in: "\(error)"))")
        }
    }
}
