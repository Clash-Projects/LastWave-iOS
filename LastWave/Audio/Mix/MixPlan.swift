import Foundation

/// How boldly Automix mixes, Apple Music style: barely there, musical, or full DJ.
enum AutomixIntensity: String, CaseIterable, Equatable, Sendable {
    case subtle, balanced, dj

    /// Longest beat-matched mix, in bars, when the songs fit well.
    var longestBars: Int { switch self { case .subtle: 8; case .balanced: 16; case .dj: 32 } }
    /// Longest automatic mix in seconds, however slow the songs are.
    var longestSeconds: TimeInterval { switch self { case .subtle: 16; case .balanced: 40; case .dj: 64 } }
    /// How far the new song may be stretched to keep time.
    var largestStretch: Double { switch self { case .subtle: 0.05; case .balanced: 0.12; case .dj: 0.16 } }
    /// How certain a beat must be before it is matched.
    var certainty: Double { switch self { case .subtle: 0.5; case .balanced: 0.38; case .dj: 0.3 } }
    /// How deep the low end is cut on the song that does not carry it, in dB.
    var bassDepth: Double { switch self { case .subtle: 18; case .balanced: 24; case .dj: 24 } }
    /// How far the bass hand-over may move from the middle to dodge a vocal or a loud outro.
    var swapFreedom: Double { switch self { case .subtle: 0.1; case .balanced: 0.2; case .dj: 0.3 } }
    /// Echo-out strength on the outgoing song, 0 to 1. Zero outside Automix.
    var echo: Double { switch self { case .subtle: 0.15; case .balanced: 0.3; case .dj: 0.45 } }
}

/// What the listener asked for.
enum MixStyle: Equatable, Sendable {
    /// A crossfade of that many seconds.
    case fade(TimeInterval)
    /// Automix. Without a length it takes what suits the songs.
    case automatic(length: TimeInterval?, matchesBeats: Bool, intensity: AutomixIntensity)

    /// For songs nobody could listen to.
    var plainLength: TimeInterval {
        switch self {
        case .fade(let length): length
        case .automatic(let length, _, _): length ?? 12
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
    /// Beat confidence 0 to 1 for each song, when a grid was heard at all.
    var oldConfidence: Double?
    var newConfidence: Double?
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

    /// Seconds of music since the mix began, or nil when it is over.
    func time(at date: Date) -> TimeInterval? { isRunning ? date.timeIntervalSince(start) * rate : nil }
}

/// A mix laid out over time, for its graphs. Zero is the moment it begins.
struct MixCourse: Equatable, Sendable {
    let plan: MixPlan
    let isMatched: Bool
    let oldBPM: Double?
    /// Counted like the old song: a matched song at half its tempo is given twice its beats.
    let newBPM: Double?
    /// The mix, with something before and after it.
    let range: ClosedRange<TimeInterval>

    init(_ plan: MixPlan) {
        self.plan = plan
        isMatched = if case .matched = plan.notes.outcome { plan.notes.oldBPM != nil } else { false }
        oldBPM = plan.notes.oldBPM
        newBPM = isMatched ? plan.notes.oldBPM.map { $0 / plan.tempo } : plan.notes.newBPM
        let before = max(3, plan.length * 0.45)
        range = -before...(plan.length + (isMatched ? plan.glideSeconds + 2 : before))
    }

    /// 0 while the songs are apart, 1 once they keep the same time.
    func meeting(at time: TimeInterval) -> Double {
        guard isMatched else { return 0 }
        let part = min(max(1 - time / range.lowerBound, 0), 1)
        return part * part * (3 - 2 * part)
    }

    /// Tempo of the new song. Before the mix, it is on its way from its own to the one it will be played at.
    func newTempo(at time: TimeInterval) -> Double? {
        guard let newBPM, let oldBPM, isMatched else { return newBPM }
        let share = time <= plan.length ? meeting(at: time) : max(0, 1 - (time - plan.length) / plan.glideSeconds)
        return newBPM + (oldBPM - newBPM) * share
    }

    func volumes(at time: TimeInterval) -> (outgoing: Double, incoming: Double) { plan.volumes(at: min(max(time / plan.length, 0), 1)) }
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
    /// 0.5 hands over evenly; higher lets the old song hold on longer (a loud outro finishing its
    /// line), lower brings the new song in sooner (a quiet outro, or its singer starting early).
    var fadeBias = 0.5
    /// How deep the low end is cut on the song that does not carry it, in dB.
    var bassDepth = 24.0
    /// Over how many seconds the new song returns to its own tempo. Bigger stretches return slower.
    var glideSeconds: TimeInterval = MixPlan.glide
    /// Echo-out on the outgoing song: wet amount 0 to 1 and the repeat spacing in seconds.
    var echoAmount = 0.0
    var echoSeconds: TimeInterval = 0.375
    var notes = MixNotes()

    /// Default seconds for the new song to return to its own tempo.
    static let glide = 6.0

    static func == (left: MixPlan, right: MixPlan) -> Bool {
        left.cueOut == right.cueOut && left.cueIn == right.cueIn && left.length == right.length && left.shape == right.shape
            && left.tempo == right.tempo && left.bassSwap?.at == right.bassSwap?.at && left.fadeBias == right.fadeBias
    }

    /// A plain fade over the last `seconds`. Short songs get a shorter one.
    static func fade(_ seconds: TimeInterval, from old: TimeInterval, to new: TimeInterval?) -> MixPlan {
        let length = min(seconds, old / 3, (new ?? .infinity) / 3)
        return MixPlan(cueOut: old - length, length: length)
    }

    /// Volumes at `progress`, 0 to 1.
    func volumes(at progress: Double) -> (outgoing: Double, incoming: Double) {
        let raw = min(max(progress, 0), 1)
        // Energy-aware shape: a biased hand-over spends more of the mix on one side, smoothly.
        let bias = min(max(fadeBias, 0.2), 0.8)
        let time = bias == 0.5 ? raw : pow(raw, exp((bias - 0.5) * 2))
        let swap = min(max(bassSwap?.at ?? 0.5, 0.15), 0.85)
        let (outgoing, incoming) = switch shape {
        case .equalPower: (cos(time * .pi / 2), sin(time * .pi / 2))
        case .holdOutgoing: (1 - pow(time, 4), sin(time * .pi / 2))
        case .bassSwap:
            time < swap
                ? (1, sin(time / swap * .pi / 2))
                : (cos((time - swap) / (1 - swap) * .pi / 2), 1)
        }
        // Two loud songs that peak on the same beat would clip. With one low end between them there is more room.
        let trim = min(1, (shape == .bassSwap ? 1.4 : 1.2) / (outgoing + incoming))
        return (outgoing * trim, incoming * trim)
    }

    /// Low end of both songs in dB.
    func bass(at progress: Double) -> (outgoing: Double, incoming: Double) {
        guard let bassSwap, length > 0 else { return (0, 0) }
        let width = max(bassSwap.seconds / length, 0.001)
        let part = min(max((progress - bassSwap.at) / width + 0.5, 0), 1)
        // Smoothstep, so the low end changes hands on the beat without a corner in the curve.
        let moved = part * part * (3 - 2 * part)
        return (-bassDepth * moved, -bassDepth * (1 - moved))
    }

    /// Below which frequency `bass` turns the songs down. The new one opens up until it has the low end, and then the old one
    /// grows thinner until nothing is left of it, as when a DJ turns the filter.
    func cutoff(at progress: Double) -> (outgoing: Double, incoming: Double) {
        guard let bassSwap, shape == .bassSwap else { return (150, 150) }
        func smooth(_ value: Double) -> Double { let part = min(max(value, 0), 1); return part * part * (3 - 2 * part) }
        let before = smooth(progress / bassSwap.at), after = smooth((progress - bassSwap.at) / (1 - bassSwap.at))
        return (150 * pow(16, after), 150 * pow(8, 1 - before))
    }

    /// Speed of the new song that many seconds after the mix. Changes twice a second: too little at a time to be heard as steps.
    func tempo(after seconds: TimeInterval) -> Double {
        // Smoothstep in half-second steps: no lurch at either end of the return.
        let stepped = min(max((seconds * 2).rounded(.down) / (glideSeconds * 2), 0), 1)
        let part = stepped * stepped * (3 - 2 * stepped)
        return tempo + (1 - tempo) * part
    }
}
