import Foundation

/// What the listener asked for.
enum MixStyle: Equatable, Sendable {
    /// A crossfade of that many seconds.
    case fade(TimeInterval)
    /// Automix. Without a length it takes what suits the songs.
    case automatic(length: TimeInterval?, matchesBeats: Bool)

    /// For songs nobody could listen to.
    var plainLength: TimeInterval {
        switch self {
        case .fade(let length): length
        case .automatic(let length, _): length ?? 8
        }
    }
}

/// What was heard in the two songs and what came of it, for the listener to look at.
struct MixNotes: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case matched(bars: Int)
        case crossfade
        /// The listener switched it off.
        case beatsOff
        case noBeat, temposApart, noFit
        /// The songs were too short, or there was no time to listen.
        case unheard
    }

    /// Nil without a steady beat.
    var oldBPM: Double?
    var newBPM: Double?
    var oldKey: SongKey?
    var newKey: SongKey?
    var outcome = Outcome.unheard
}

/// A mix as the player shows it.
struct MixStatus: Equatable, Sendable {
    var plan: MixPlan
    var isAutomatic: Bool
    var old: Track
    var new: Track
    var start: Date
    /// The speed the listener chose.
    var rate = 1.0
    var isRunning = true

    private func passed(at date: Date) -> TimeInterval { isRunning ? max(0, date.timeIntervalSince(start)) : .infinity }
    func progress(at date: Date) -> Double { min(1, passed(at: date) * rate / plan.length) }
    /// How fast the new song plays compared to its own tempo.
    func tempo(at date: Date) -> Double { plan.tempo(after: passed(at: date) - plan.length / rate) }
}

/// How one song gives way to the next. Times are in seconds, on the timeline of the song they belong to.
struct MixPlan: Equatable, Sendable {
    enum Shape: Sendable {
        case equalPower
        /// The old song keeps its level until its last hit.
        case holdOutgoing
        /// Both play at full level, but only one has its low end.
        case bassSwap
    }

    /// Where the mix begins in the old song.
    var cueOut: TimeInterval
    /// Where the new song comes in.
    var cueIn: TimeInterval = 0
    var length: TimeInterval
    var shape = Shape.equalPower
    /// Speed of the new song during the mix.
    var tempo = 1.0
    /// How far into the mix, 0 to 1, the low end changes over, and how long that takes.
    var bassSwap: (at: Double, seconds: TimeInterval)?
    var notes = MixNotes()

    /// Over how many seconds the new song returns to its own tempo.
    static let glide = 6.0

    static func == (left: MixPlan, right: MixPlan) -> Bool {
        left.cueOut == right.cueOut && left.cueIn == right.cueIn && left.length == right.length && left.shape == right.shape
            && left.tempo == right.tempo && left.bassSwap?.at == right.bassSwap?.at
    }

    /// A plain fade over the last `seconds`. Short songs get a shorter one.
    static func fade(_ seconds: TimeInterval, from old: TimeInterval, to new: TimeInterval?) -> MixPlan {
        let length = min(seconds, old / 3, (new ?? .infinity) / 3)
        return MixPlan(cueOut: old - length, length: length)
    }

    /// Volumes at `progress`, 0 to 1.
    func volumes(at progress: Double) -> (outgoing: Double, incoming: Double) {
        let time = min(max(progress, 0), 1)
        let (outgoing, incoming) = switch shape {
        case .equalPower: (cos(time * .pi / 2), sin(time * .pi / 2))
        case .holdOutgoing: (1 - pow(time, 4), sin(time * .pi / 2))
        case .bassSwap: time < 0.5 ? (1, sin(time * .pi)) : (cos((time - 0.5) * .pi), 1)
        }
        // Two loud songs that peak on the same beat would clip. With one low end between them there is more room.
        let trim = min(1, (shape == .bassSwap ? 1.4 : 1.2) / (outgoing + incoming))
        return (outgoing * trim, incoming * trim)
    }

    /// Low end of both songs in dB.
    func bass(at progress: Double) -> (outgoing: Double, incoming: Double) {
        guard let bassSwap, length > 0 else { return (0, 0) }
        let width = max(bassSwap.seconds / length, 0.001)
        let moved = min(max((progress - bassSwap.at) / width + 0.5, 0), 1)
        return (-24 * moved, -24 * (1 - moved))
    }

    /// Below which frequency `bass` turns the songs down. The new one opens up until it has the low end, and then the old one
    /// grows thinner until nothing is left of it, as when a DJ turns the filter.
    func cutoff(at progress: Double) -> (outgoing: Double, incoming: Double) {
        guard let bassSwap, shape == .bassSwap else { return (150, 150) }
        let before = min(max(progress / bassSwap.at, 0), 1), after = min(max((progress - bassSwap.at) / (1 - bassSwap.at), 0), 1)
        return (150 * pow(8, after), 150 * pow(4, 1 - before))
    }

    /// Speed of the new song that many seconds after the mix. Changes twice a second: too little at a time to be heard as steps.
    func tempo(after seconds: TimeInterval) -> Double {
        let part = min(max((seconds * 2).rounded(.down) / (Self.glide * 2), 0), 1)
        return tempo + (1 - tempo) * part
    }
}
