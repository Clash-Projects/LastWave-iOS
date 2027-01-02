import Foundation

/// How much of one play has really been heard, and who has been told. Make a new one for every play.
/// Heard time is unique song seconds: seeking back and replaying a passage does not count it twice,
/// seeking forward over a passage never counts it, and playback rate is honoured.
@MainActor
struct PlayProgress {
    private(set) var heard: TimeInterval = 0
    private var ranges: [(start: TimeInterval, end: TimeInterval)] = []
    private var startedAt: Date?
    private var track: Track?
    private var lastDuration: TimeInterval = 0
    private var listenID = UUID()
    private var isRecorded = false
    private var isCounted = false
    private var isFinished = false

    /// `elapsed` is wall time since the last call, `position` moved from `old` to `new` in it.
    mutating func advance(
        _ track: Track, from old: TimeInterval, to new: TimeInterval, elapsed: TimeInterval, duration: TimeInterval,
        rate: Double = 1, now: Date = .now, library: any LibraryStoring, observer: (any PlayObserving)?
    ) {
        // Neither a jump nor time spent loading is listening: the clock and the song must both
        // have moved, at roughly the playback rate (small tolerance for tick jitter).
        let advance = new - old
        let expected = elapsed * max(rate, 0.25)
        if advance > 0, elapsed > 0, advance <= expected * 1.6 + 0.35 {
            addRange(from: old, to: new)
        }
        if self.track == nil { self.track = track }
        if duration > 0 { lastDuration = duration }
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
            observer?.songCounted(Listen(track, startedAt: startedAt, duration: duration, heardSeconds: cappedHeard(duration), id: listenID))
        }
    }

    /// The play is over (track changed, ended, or stopped): report final heard seconds once.
    mutating func finish(observer: (any PlayObserving)?) {
        guard !isFinished, isCounted, let track, track.podcast == nil, let startedAt else { return }
        isFinished = true
        observer?.songFinished(Listen(track, startedAt: startedAt, duration: lastDuration, heardSeconds: cappedHeard(lastDuration), id: listenID))
    }

    private func cappedHeard(_ duration: TimeInterval) -> TimeInterval {
        duration > 0 ? min(heard, duration) : heard
    }

    private mutating func addRange(from start: TimeInterval, to end: TimeInterval) {
        ranges.append((max(0, start), max(0, end)))
        ranges.sort { $0.start < $1.start }
        var merged: [(start: TimeInterval, end: TimeInterval)] = []
        for range in ranges {
            if let last = merged.last, range.start <= last.end + 0.01 {
                merged[merged.count - 1].end = max(last.end, range.end)
            } else {
                merged.append(range)
            }
        }
        ranges = merged
        heard = merged.reduce(0) { $0 + ($1.end - $1.start) }
    }
}
