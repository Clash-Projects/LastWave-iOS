import Foundation

enum AppLink {
    static let home = URL(string: "lastwave://home")!
    static let nowPlaying = URL(string: "lastwave://nowplaying")!
}

extension PlaybackSnapshot {
    static let widgetKind = "NowPlaying"

    /// For the widget gallery while nothing is playing.
    static let sample = PlaybackSnapshot(
        current: Item(id: "sample", title: "Paper Lanterns", artist: "Mira Vale"), duration: 214, position: 74
    )

    /// Where playback is at `date` if nobody touches it.
    func position(at date: Date) -> TimeInterval {
        let reached = max(0, position + (isPlaying ? date.timeIntervalSince(updatedAt) : 0))
        return duration > 0 ? min(reached, duration) : reached
    }

    var progress: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }

    /// From the start to the end of the song on the clock; nil when paused or when the length is unknown.
    var playingInterval: ClosedRange<Date>? {
        guard current != nil, isPlaying, duration > 0 else { return nil }
        let start = updatedAt.addingTimeInterval(-position)
        return start...start.addingTimeInterval(duration)
    }

    /// The song after it ran out without a word from the app.
    var ended: PlaybackSnapshot {
        guard let end = playingInterval?.upperBound else { return self }
        var copy = self
        copy.isPlaying = false
        copy.position = duration
        copy.updatedAt = end
        return copy
    }

    /// What widgets show from `now` on: the song, then its end.
    func timeline(from now: Date) -> [(date: Date, snapshot: PlaybackSnapshot)] {
        guard let end = playingInterval?.upperBound else { return [(now, self)] }
        return end > now ? [(now, self), (end, ended)] : [(now, ended)]
    }

    /// False when widgets already show this, since their progress moves by itself.
    func needsRedraw(after old: PlaybackSnapshot) -> Bool {
        current != old.current || isPlaying != old.isPlaying || isLiked != old.isLiked
            || abs(duration - old.duration) > 0.5
            || abs(position - old.position(at: updatedAt)) > 1
    }
}

extension PlaybackActivityAttributes.ContentState {
    init(_ snapshot: PlaybackSnapshot, item: PlaybackSnapshot.Item, lyricLine: String?, cover: Data? = nil) {
        self.init(
            trackID: item.id,
            title: item.title.clipped(),
            artist: item.artist.clipped(),
            isPlaying: snapshot.isPlaying,
            isLiked: snapshot.isLiked,
            duration: snapshot.duration,
            position: snapshot.position,
            updatedAt: snapshot.updatedAt,
            lyricLine: lyricLine?.clipped(),
            cover: cover
        )
    }

    var snapshot: PlaybackSnapshot {
        PlaybackSnapshot(
            current: .init(id: trackID, title: title, artist: artist), isPlaying: isPlaying, isLiked: isLiked,
            duration: duration, position: position, updatedAt: updatedAt
        )
    }
}

private extension String {
    /// Keeps an activity's state under the 4 KB limit; far longer than any line that fits on screen.
    func clipped(toBytes limit: Int = 200) -> String {
        guard utf8.count > limit else { return self }
        var used = 0
        let kept = prefix { character in
            used += character.utf8.count
            return used < limit
        }
        return String(kept) + "…"
    }
}
