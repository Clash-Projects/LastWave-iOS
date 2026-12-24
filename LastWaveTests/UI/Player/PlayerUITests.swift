import SwiftUI
import Testing
@testable import LastWave

struct LyricsTimingTests {
    private func line(_ id: Int, _ start: Double, _ end: Double, _ role: LyricLine.Role = .lead) -> LyricLine {
        LyricLine(id: id, text: "line \(id)", start: start, end: end, role: role)
    }

    @Test func followsTheLineThatStartedLast() {
        let lines = [line(0, 2, 4), line(1, 4, 6)]
        #expect(LyricsTiming.current(in: lines, at: 1) == .init(focus: nil, lit: []))
        #expect(LyricsTiming.current(in: lines, at: 2) == .init(focus: 0, lit: [0]))
        #expect(LyricsTiming.current(in: lines, at: 4) == .init(focus: 1, lit: [1]))
        #expect(LyricsTiming.current(in: lines, at: 60) == .init(focus: 1, lit: [1]))
    }

    @Test func lineStaysLitThroughAShortGap() {
        let lines = [line(0, 0, 2), line(1, 4, 6)]
        #expect(LyricsTiming.current(in: lines, at: 3) == .init(focus: 0, lit: [0]))
    }

    @Test func overlappingDuetLinesAreLitTogether() {
        let lines = [line(0, 0, 10), line(1, 3, 5, .duet)]
        #expect(LyricsTiming.current(in: lines, at: 4) == .init(focus: 1, lit: [0, 1]))
        #expect(LyricsTiming.current(in: lines, at: 7) == .init(focus: 1, lit: [0]))
    }

    @Test func backgroundVocalsLightUpWithoutMovingThePanel() {
        let lines = [line(0, 0, 5), line(1, 3, 6, .background), line(2, 8, 9)]
        #expect(LyricsTiming.current(in: lines, at: 4) == .init(focus: 0, lit: [0, 1]))
        #expect(LyricsTiming.current(in: lines, at: 5.5) == .init(focus: 0, lit: [1]))
        #expect(LyricsTiming.current(in: lines, at: 7) == .init(focus: 0, lit: [0]))
    }

    @Test func wordFill() {
        #expect(LyricsTiming.fill(from: 2, to: 4, at: 1.9) == 0)
        #expect(LyricsTiming.fill(from: 2, to: 4, at: 3) == 0.5)
        #expect(LyricsTiming.fill(from: 2, to: 4, at: 4) == 1)
        // Words without a length must not divide by zero.
        #expect(LyricsTiming.fill(from: 2, to: 2, at: 2) == 1)
    }

    @Test func interludesFillLongSilencesOnly() {
        // The long line 0 still sounds when line 1 ends, so only the silence after it counts.
        let lines = LyricsTiming.addingInterludes(to: [line(0, 6, 20), line(1, 7, 9), line(2, 23, 25), line(3, 31, 33)])
        #expect(lines.map(\.id) == Array(0...5))
        #expect(lines.map(\.text) == ["", "line 0", "line 1", "line 2", "", "line 3"])
        #expect(lines[0].start == 0 && lines[0].end == 6)
        #expect(lines[4].start == 25 && lines[4].end == 31)
    }
}

struct QueueSectionsTests {
    private func entries(_ autoplay: [Bool]) -> [QueueEntry] {
        autoplay.enumerated().map { QueueEntry(track: Track(id: "\($0)", title: "", artists: []), isFromAutoplay: $1) }
    }

    @Test func splitsAroundTheCurrentSong() {
        let queue = entries([false, false, false, false, true, true])
        let sections = QueueSections(queue: queue, currentIndex: 2, showsAutoplay: true)
        #expect(sections.history == Array(queue[0..<2]))
        #expect(sections.upNext == [queue[3]])
        #expect(sections.autoplay == Array(queue[4...]))
        #expect(queue[sections.upNextStart] == sections.upNext.first)
        #expect(queue[sections.autoplayStart] == sections.autoplay.first)
    }

    @Test func autoplayHeadingNeedsTheSetting() {
        let sections = QueueSections(queue: entries([false, true]), currentIndex: 0, showsAutoplay: false)
        #expect(sections.upNext.count == 1)
        #expect(sections.autoplay.isEmpty)
    }

    @Test func playOrderIsKeptWhenASongIsQueuedAfterAutoplay() {
        let queue = entries([false, true, false, true])
        let sections = QueueSections(queue: queue, currentIndex: 0, showsAutoplay: true)
        #expect(sections.upNext + sections.autoplay == Array(queue[1...]))
        #expect(sections.autoplay == [queue[3]])
    }

    @Test func edges() {
        let queue = entries([false, false])
        #expect(QueueSections(queue: [], currentIndex: nil, showsAutoplay: true).upNext.isEmpty)
        #expect(QueueSections(queue: queue, currentIndex: nil, showsAutoplay: true).upNext == queue)
        let last = QueueSections(queue: queue, currentIndex: 1, showsAutoplay: true)
        #expect(last.history == [queue[0]])
        #expect(last.upNext.isEmpty)
    }
}

@MainActor
struct ArtworkPaletteTests {
    private func pixels(_ areas: [(count: Int, rgb: [UInt8])]) -> [UInt8] {
        areas.flatMap { area in (0..<area.count).flatMap { _ in area.rgb + [255] } }
    }

    @Test func findsTheMainColours() {
        let colors = ArtworkPalette.dominantColors(in: pixels([(600, [200, 30, 30]), (300, [20, 40, 210]), (124, [128, 128, 128])]))
        #expect(colors.count == 3)
        #expect(colors[0].red > 0.7 && colors[0].blue < 0.2)
        #expect(colors[1].blue > 0.7)
    }

    @Test(arguments: [[255, 255, 255], [255, 240, 0], [0, 0, 0], [90, 200, 250]] as [[UInt8]])
    func whiteTextStaysReadable(rgb: [UInt8]) {
        let palette = ArtworkPalette(dominant: ArtworkPalette.dominantColors(in: pixels([(1024, rgb)])))
        #expect(palette.colors.count == 3)
        for color in palette.colors {
            // 70 % white, as artist names and times use; large lyrics only need 3:1.
            for (opacity, ratio) in [(Float(0.7), Float(4.5)), (Float(LyricOpacity.other), 3)] {
                func mix(_ channel: Float) -> Float { opacity + (1 - opacity) * channel }
                let text = Color.Resolved(red: mix(color.red), green: mix(color.green), blue: mix(color.blue))
                #expect((text.luminance + 0.05) / (color.luminance + 0.05) >= ratio)
            }
        }
    }

    @Test func drawnDemoCoversHaveColours() async throws {
        let url = try #require(DemoContent.tracks.first?.artworkURL)
        let palette = try #require(await ArtworkPalette.load(url))
        #expect(palette != .neutral)
        #expect(ArtworkPalette.cached(url) == palette)
    }
}

@MainActor
struct PlayerShellTests {
    @Test func clockTimes() {
        #expect(playbackTime(7.9) == "0:07")
        #expect(playbackTime(187) == "3:07")
        #expect(playbackTime(3_765) == "1:02:45")
        #expect(playbackTime(.nan) == "0:00")
        #expect(playbackTime(-3) == "0:00")
    }

    @Test func screenshotsOpenTheRightPlace() {
        let settings = Navigator()
        settings.show(.equalizer)
        #expect(settings.tab == .home)
        #expect(settings.paths[.home] == [.settings, .equalizer])

        let results = Navigator()
        results.show(.searchResults)
        #expect(results.tab == .search && !results.searchQuery.isEmpty)

        let queue = Navigator()
        queue.show(.queue)
        #expect(queue.isNowPlayingOpen && queue.nowPlayingPanel == .queue)
    }

    @Test func widgetLinksOpenThePlayer() {
        let navigator = Navigator()
        navigator.open(AppLink.nowPlaying, hasSong: false)
        #expect(!navigator.isNowPlayingOpen)
        navigator.open(AppLink.nowPlaying, hasSong: true)
        #expect(navigator.isNowPlayingOpen)
        navigator.tab = .library
        navigator.open(AppLink.home, hasSong: true)
        #expect(!navigator.isNowPlayingOpen && navigator.tab == .home)
    }
}
