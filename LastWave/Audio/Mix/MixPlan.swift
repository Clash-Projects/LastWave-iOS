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
}
