import Foundation

/// How much of one play has really been heard, and who has been told. Make a new one for every play.
@MainActor
struct PlayProgress {
    private(set) var heard: TimeInterval = 0
    private var startedAt: Date?
    private var isRecorded = false
    private var isCounted = false

    /// `elapsed` is wall time since the last call, `position` moved from `old` to `new` in it.
    mutating func advance(
        _ track: Track, from old: TimeInterval, to new: TimeInterval, elapsed: TimeInterval, duration: TimeInterval,
        now: Date = .now, library: any LibraryStoring, observer: (any PlayObserving)?
    ) {
        // Neither a jump nor time spent loading is listening: the clock and the song must both have moved.
        let advance = new - old
        if advance > 0, advance <= elapsed * 4 { heard += min(advance, elapsed) }
        // Episodes keep their place in the podcast store; history, Stats and scrobbling are for music.
        guard track.podcast == nil else { return }

        let startedAt = self.startedAt ?? now
        if self.startedAt == nil {
            self.startedAt = startedAt
            observer?.songStarted(track)
        }
        if !isRecorded, heard >= (duration > 0 ? min(30, duration / 2) : 30) {
            isRecorded = true
            library.recordPlay(track)
        }
        if !isCounted, let threshold = Listen.threshold(for: duration), heard >= threshold {
            isCounted = true
            observer?.songCounted(Listen(track, startedAt: startedAt, duration: duration))
        }
    }
}
