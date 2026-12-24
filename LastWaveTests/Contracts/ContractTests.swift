import Foundation
import Testing
@testable import LastWave

@MainActor
struct ContractTests {
    @Test func demoQueueMoveKeepsTheCurrentSong() {
        let player = DemoPlayer()
        let playing = player.current
        player.moveQueue(fromOffsets: [0], toOffset: 3)
        #expect(player.currentIndex == 2)
        #expect(player.current == playing)
    }

    @Test func qualityBadges() {
        #expect(StreamQuality(codec: .flac, bitDepth: 16, sampleRate: 44_100).badge == "Lossless")
        #expect(StreamQuality(codec: .flac, bitDepth: 24, sampleRate: 96_000).badge == "Hi-Res Lossless")
        #expect(StreamQuality(codec: .eac3, isAtmos: true).badge == "Dolby Atmos")
        #expect(StreamQuality(codec: .aac, bitrate: 256_000).detail == "AAC · 256 kbps")
    }

    @Test func settingsSurviveARelaunch() throws {
        let name = "test-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let settings = AppSettings(store: store)
        settings.wifiQuality = .atmos
        settings.equalizer.gains[3] = 4.5
        let reloaded = AppSettings(store: store)
        #expect(reloaded.wifiQuality == .atmos)
        #expect(reloaded.equalizer.gains[3] == 4.5)
    }
}
