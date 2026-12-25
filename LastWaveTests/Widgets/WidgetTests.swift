import Foundation
import Testing
import UIKit
@testable import LastWave

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func playing(position: TimeInterval = 30, duration: TimeInterval = 200) -> PlaybackSnapshot {
    PlaybackSnapshot(
        current: .init(id: "a", title: "Paper Lanterns", artist: "Mira Vale"),
        isPlaying: true, duration: duration, position: position, updatedAt: start
    )
}

struct SnapshotTimingTests {
    // On the main actor, like the bridge, so no other test writes the file in between.
    @MainActor @Test func roundTrip() throws {
        let snapshot = playing()
        #expect(try JSONDecoder().decode(PlaybackSnapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)
        // Without the App Group nothing is stored, and reading gives the empty state instead of a crash.
        try SharedContainer.save(snapshot)
        #expect(SharedContainer.loadSnapshot() == (SharedContainer.url == nil ? .empty : snapshot))
    }

    @Test func findsTheGroupThatASignerMadeUp() {
        let ours = SharedContainer.configuredGroupID
        let profile = Data([0x30, 0x82, 0xFF]) + Data("""
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict>
        <key>com.apple.security.application-groups</key><array><string>group.other</string><string>\(ours).TEAM</string></array>
        </dict></dict></plist>
        """.utf8) + Data([0xA0, 0x00])
        #expect(SharedContainer.groupIDs(renamed: [], profile: profile) == ["\(ours).TEAM", ours, "group.other"])
        #expect(SharedContainer.groupIDs(renamed: ["\(ours).ALT"], profile: nil) == ["\(ours).ALT", ours])
        #expect(SharedContainer.groupIDs(renamed: [], profile: Data("<?xml broken".utf8)) == [ours])
    }

    @Test func playingSongGetsAnEntryForItsEnd() throws {
        let entries = playing().timeline(from: start.addingTimeInterval(10))
        #expect(entries.map(\.date) == [start.addingTimeInterval(10), start.addingTimeInterval(170)])
        let last = try #require(entries.last).snapshot
        #expect(!last.isPlaying)
        #expect(last.progress == 1)
    }

    @Test func songThatShouldHaveEndedIsNotShownAsPlaying() {
        let entries = playing(position: 199.5).timeline(from: start.addingTimeInterval(1))
        #expect(entries.map(\.snapshot.isPlaying) == [false])
    }

    @Test func pausedEmptyAndUnknownLengthGetOneEntry() {
        var paused = playing()
        paused.isPlaying = false
        for snapshot in [paused, .empty, playing(duration: 0)] {
            let entries = snapshot.timeline(from: start)
            #expect(entries.map(\.date) == [start])
            #expect(entries.map(\.snapshot) == [snapshot])
        }
    }

    @Test func playingOnNeedsNoRedraw() {
        var later = playing(position: 90.4)
        later.updatedAt = start.addingTimeInterval(60)
        #expect(!later.needsRedraw(after: playing()))
    }

    @Test func realChangesNeedARedraw() {
        let changes: [(inout PlaybackSnapshot) -> Void] = [
            { $0.current?.id = "b" }, { $0.isPlaying = false }, { $0.isLiked = true },
            { $0.position = 60 }, { $0.position = 0 }, { $0.duration = 100 }, { $0.current = nil },
        ]
        for change in changes {
            var changed = playing()
            change(&changed)
            #expect(changed.needsRedraw(after: playing()), "\(changed)")
        }
    }

    @Test(arguments: ["Long ", "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\"\\", "\u{6B4C}"])
    func activityStateStaysUnderFourKilobytes(text: String) throws {
        let long = String(repeating: text, count: 3_000)
        let item = PlaybackSnapshot.Item(id: "dQw4w9WgXcQ", title: long, artist: long)
        let state = PlaybackActivityAttributes.ContentState(playing(), item: item, lyricLine: long, cover: Data((0..<1_500).map { UInt8($0 % 251) }))
        #expect(try JSONEncoder().encode(state).count < 4_096)
        #expect(state.title.hasPrefix(text))
        #expect(state.title.hasSuffix("…"))
    }
}

struct SharedArtworkTests {
    @Test func coverIsOnlyShownForItsOwnSong() throws {
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 180)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        let shared = SharedArtwork(wide, for: "a_B-9")
        #expect(UIImage(data: shared.jpeg)?.size == CGSize(width: 480, height: 480))
        try shared.write(to: file)

        let cover = try #require(SharedArtwork.image(for: "a_B-9", side: 56, file: file))
        #expect(cover.size == CGSize(width: 56, height: 56))
        // Noise is the hardest picture to make small.
        let noise = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96)).image { context in
            for x in 0..<96 {
                for y in 0..<96 {
                    UIColor(hue: .random(in: 0...1), saturation: 1, brightness: .random(in: 0...1), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
        for picture in [wide, noise] {
            let tiny = try #require(SharedArtwork.tiny(picture))
            #expect(tiny.count <= 1_500 && UIImage(data: tiny) != nil)
        }
        #expect(SharedArtwork.image(for: "another", side: 56, file: file) == nil)
        #expect(SharedArtwork.image(for: "a_B-9", side: 56, file: nil) == nil)
    }
}

@MainActor
@Suite(.serialized)
struct NowPlayingBridgeTests {
    private let player = DemoPlayer()
    private let library = DemoLibrary()
    private let bridge: NowPlayingBridge

    init() throws {
        let settings = AppSettings(store: try #require(UserDefaults(suiteName: "widget-tests")))
        settings.liveActivities = false
        bridge = NowPlayingBridge(player: player, library: library, lyrics: DemoLyrics(), settings: settings)
        bridge.start()
    }

    @Test func commandsTakeEffectBeforeTheyReturn() async throws {
        let run = try #require(PlaybackCommandRouter.handler)
        let first = try #require(player.current)

        await run(.togglePlayPause)
        #expect(player.state == .paused)
        #expect(bridge.snapshot?.isPlaying == false)

        await run(.toggleLike)
        #expect(!library.isLiked(first.id))
        #expect(bridge.snapshot?.isLiked == false)

        await run(.next)
        #expect(bridge.snapshot?.current?.id == DemoContent.tracks[1].id)

        await run(.previous)
        #expect(bridge.snapshot?.current?.id == first.id)
    }

    @Test func followsThePlayerAndReloadsOnlyForChanges() async throws {
        var reloads = 0
        bridge.reloadWidgets = { reloads += 1 }
        try await until { bridge.snapshot != nil }

        player.seek(to: 100)
        try await until { (bridge.snapshot?.position ?? 0) > 99 }
        player.pause()
        try await until { bridge.snapshot?.isPlaying == false }

        try await Task.sleep(for: .milliseconds(300)) // the cover may still cause one redraw
        let settled = reloads
        #expect(settled >= 2)
        player.seek(to: player.position + 0.5)
        player.setShuffled(true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(reloads == settled)
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }
}
