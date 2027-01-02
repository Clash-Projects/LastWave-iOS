import Foundation

/// What Smart Arrange knows about a song: tempo, key and energy when it has listened,
/// nothing when it has not (metadata then carries the ordering).
struct TrackFacts: Equatable, Sendable {
    var bpm: Double?
    var key: SongKey?
    var energy: Double?
    var isEmpty: Bool { bpm == nil && key == nil && energy == nil }
}

/// Spotify-style Smart Arrange: order what is coming next as a chain where each song
/// sits well after the one before it, so Automix has transitions it can actually land.
/// Nearest neighbour from the current song; tempo first, then key, then energy.
enum SmartArrange {
    static func order(current: Track?, currentFacts: TrackFacts?, upcoming: [QueueEntry], facts: [Track.ID: TrackFacts]) -> [QueueEntry] {
        var remaining = upcoming
        var arranged: [QueueEntry] = []
        var previous = current
        var previousFacts = currentFacts
        while !remaining.isEmpty {
            let best = remaining.indices.min {
                cost(from: previous, previousFacts, to: remaining[$0], facts[remaining[$0].track.id])
                    < cost(from: previous, previousFacts, to: remaining[$1], facts[remaining[$1].track.id])
            } ?? 0
            let next = remaining.remove(at: best)
            arranged.append(next)
            previous = next.track
            previousFacts = facts[next.track.id]
        }
        return arranged
    }

    /// Lower is a smoother transition. Unknown facts cost a flat middle amount, so a
    /// known good match wins but an unheard song is not exiled to the end.
    static func cost(from: Track?, _ fromFacts: TrackFacts?, to entry: QueueEntry, _ toFacts: TrackFacts?) -> Double {
        var cost = 0.0
        if let fromBPM = fromFacts?.bpm, let toBPM = toFacts?.bpm {
            cost += abs(MixPlanner.tempo(from: fromBPM, to: toBPM) - 1) * 220
        } else {
            cost += 10
        }
        if let fromKey = fromFacts?.key, let toKey = toFacts?.key {
            if fromKey.clashes(with: toKey) { cost += 22 }
            let steps = abs(fromKey.number - toKey.number)
            cost += Double(min(steps, 12 - steps)) * 2
        } else {
            cost += 5
        }
        if let fromEnergy = fromFacts?.energy, let toEnergy = toFacts?.energy {
            cost += min(abs(fromEnergy - toEnergy), 18) * 0.8
        }
        // Metadata fallback and variety: the same artist back to back rarely mixes best.
        if let from, from.primaryArtist == entry.track.primaryArtist, !from.primaryArtist.isEmpty { cost += 7 }
        if let from, let album = from.album?.id, album == entry.track.album?.id { cost -= 4 }
        if let fromDuration = from?.duration, let toDuration = entry.track.duration {
            cost += min(abs(fromDuration - toDuration) / 60, 4)
        }
        return cost
    }

    /// Mean tempo gap across the arranged chain, for the note shown to the listener.
    static func meanTempoGap(currentFacts: TrackFacts?, arranged: [QueueEntry], facts: [Track.ID: TrackFacts]) -> Double? {
        var previous = currentFacts?.bpm
        var gaps: [Double] = []
        for entry in arranged {
            if let bpm = facts[entry.track.id]?.bpm {
                if let previous { gaps.append(abs(MixPlanner.tempo(from: previous, to: bpm) - 1) * 100) }
                previous = bpm
            }
        }
        guard !gaps.isEmpty else { return nil }
        return gaps.reduce(0, +) / Double(gaps.count)
    }
}
