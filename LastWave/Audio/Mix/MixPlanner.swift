import Foundation

/// Chooses how two songs meet. They are matched beat to beat only when both beats are certain and the tempos close;
/// anything else gets a fade that suits the way the old song ends, since a wrong match sounds worse than a clean fade.
struct MixPlanner {
    struct Song: Sendable {
        var duration: TimeInterval
        /// The end of the old song or the beginning of the new one.
        var analysis: SongAnalysis?
        /// When somebody sings; nil when nobody knows.
        var singing: [ClosedRange<TimeInterval>]?

        func isSung(at time: TimeInterval) -> Bool { singing?.contains { $0.contains(time) } ?? false }
        func isSung(in range: ClosedRange<TimeInterval>) -> Bool { singing?.contains { $0.overlaps(range) } ?? false }
    }

    static let shortest: TimeInterval = 30
    private static let certain = 0.6
    private static let largestStretch = 0.06

    private let old: Song
    private let new: Song
    /// Where the old song really ends and the new one really starts, without silence.
    private let end: TimeInterval
    private let start: TimeInterval

    /// Nil for jingles and other short pieces.
    static func plan(from old: Song, to new: Song, style: MixStyle) -> MixPlan? {
        guard old.duration >= shortest, new.duration >= shortest else { return nil }
        let planner = MixPlanner(old: old, new: new)
        switch style {
        case .fade(let length): return planner.fade(over: length, shape: .equalPower)
        case .automatic(let length, let matchesBeats): return (matchesBeats ? planner.beatMatch(length) : nil) ?? planner.fade(length)
        }
    }

    private init(old: Song, new: Song) {
        self.old = old
        self.new = new
        end = min(max(old.analysis?.audible?.upperBound ?? old.duration, old.duration - 20), old.duration)
        start = min(max(new.analysis?.audible?.lowerBound ?? 0, 0), 10)
    }

    // MARK: Beat to beat

    /// `wanted` seconds become the nearest number of bars that musicians count in.
    private func beatMatch(_ wanted: TimeInterval?) -> MixPlan? {
        guard let ending = old.analysis, let opening = new.analysis, let oldGrid = ending.grid, let newGrid = opening.grid,
              oldGrid.confidence >= Self.certain, newGrid.confidence >= Self.certain else { return nil }
        // Half and double time count as the same tempo.
        let tempos: [Double] = [0.5, 1, 2].map { (factor: Double) -> Double in oldGrid.bpm / (newGrid.bpm * factor) }
        let tempo: Double = tempos.min { abs($0 - 1) < abs($1 - 1) } ?? 0
        guard abs(tempo - 1) <= Self.largestStretch else { return nil }

        let bar = oldGrid.bar
        let clash = if let first = ending.key, let second = opening.key { first.clashes(with: second) } else { false }
        // Keys that clash should hardly meet.
        let longest = clash || 8 * bar > 20 ? 4 : 8
        let choices = if let wanted {
            [[2, 4, 8, 12, 16].min { abs(Double($0) * bar - wanted) < abs(Double($1) * bar - wanted) } ?? 8]
        } else {
            [8, 4].filter { $0 <= longest }
        }
        var best: (plan: MixPlan, score: Double)?
        for bars in choices {
            let length = Double(bars) * bar
            let latest = oldGrid.downbeat(atOrBefore: end - length)
            for back in 0...4 {
                let cueOut = latest - Double(back) * bar
                guard cueOut >= ending.range.lowerBound, cueOut >= old.duration / 2 else { break }
                for cueIn in entries(newGrid, opening, span: length * tempo) {
                    let plan = MixPlan(
                        cueOut: cueOut, cueIn: cueIn, length: length, shape: .bassSwap, tempo: tempo, bassSwap: (0.5, oldGrid.beat)
                    )
                    let voices = Voices(plan, old: old, new: new)
                    guard wanted != nil || voices.clash <= 1.5 else { continue }
                    let leaves = rise(in: ending, at: cueOut, within: bar / 4, onlyUp: false)
                    let arrives = rise(in: opening, at: cueIn + length * tempo, within: bar / 4, onlyUp: true)
                    let skipped: Double = max(0, cueIn - opening.range.lowerBound) / bar * 0.75
                    let early: Double = Double(back) * 1.5
                    let short: Double = wanted == nil ? Double(longest / bars - 1) * 2 : 0
                    let score: Double = leaves + arrives - early - short - voices.cost - skipped
                    if score > (best?.score ?? -Double.infinity) { best = (plan, score) }
                }
            }
        }
        return best?.plan
    }

    /// The first bar, or a later one from which a drop or chorus lands right as the mix ends.
    private func entries(_ grid: BeatGrid, _ opening: SongAnalysis, span: TimeInterval) -> [TimeInterval] {
        let first = grid.downbeat(atOrAfter: start)
        let drops = opening.sections.filter { $0.rise > 0 }.map { grid.downbeat(atOrBefore: $0.time - span + grid.bar / 4) }
        return ([first] + drops.filter { $0 > first && $0 <= first + 8 * grid.bar }).filter { $0 >= 0 && $0 + span <= opening.range.upperBound }
    }

    /// How clearly a section begins there, in dB.
    private func rise(in analysis: SongAnalysis, at time: TimeInterval, within reach: TimeInterval, onlyUp: Bool) -> Double {
        let near = analysis.sections.filter { abs($0.time - time) <= reach && (!onlyUp || $0.rise > 0) }
        return min(near.map { abs($0.rise) }.max() ?? 0, 8)
    }

    // MARK: Fade

    /// Between sound and sound, so that no part of it is spent on silence.
    private func fade(over seconds: TimeInterval, shape: MixPlan.Shape) -> MixPlan {
        let length = min(seconds, old.duration / 3, new.duration / 3)
        let swaps = shape == .bassSwap
        return MixPlan(cueOut: end - length, cueIn: start, length: length, shape: shape, bassSwap: swaps ? (0.5, 1.5) : nil)
    }

    private func fade(_ wanted: TimeInterval?) -> MixPlan {
        if let wanted {
            return fade(over: wanted, shape: old.analysis?.ending == .cold ? .holdOutgoing : wanted >= 6 ? .bassSwap : .equalPower)
        }
        var length: TimeInterval = 6
        var shape = MixPlan.Shape.equalPower
        switch old.analysis?.ending {
        case nil: length = 8
        case .fadeOut(let from): length = min(max(end - from, 6), 12)
        case .cold:
            // The last hit stays audible, and the new song takes over as it stops.
            shape = .holdOutgoing
            length = new.analysis?.startsCold == true ? 0.5 : 2
        case .natural: break
        }
        // Wait for the singer: a line that is still running would be turned down in the middle of a word.
        if shape == .equalPower {
            let cueOut = end - length
            if let line = old.singing?.filter({ $0.lowerBound < cueOut + length * 0.75 && $0.upperBound > cueOut }).map(\.upperBound).max() {
                length = end - min(line, end - 3)
            }
        }
        // Nor should the new singer start while the new song is still faint.
        if let line = new.singing?.first(where: { $0.upperBound > start })?.lowerBound, line < start + length / 2 {
            length = min(max(3, (line - start) * 2), length)
        }
        if length > 4, old.isSung(in: (end - length)...end), new.isSung(in: start...(start + length)) { length = 4 }

        return fade(over: length, shape: shape == .equalPower && length >= 6 ? .bassSwap : shape)
    }

    /// What a mix does to the singing in both songs.
    private struct Voices {
        /// Seconds in which both are heard singing.
        var clash = 0.0
        var cost = 0.0

        init(_ plan: MixPlan, old: Song, new: Song) {
            let steps = 128
            var isOldFaint = false, cutsLine = false
            var clearAt = plan.cueIn + plan.length * plan.tempo
            var isNewFaint = true
            for step in 0...steps {
                let progress = Double(step) / Double(steps)
                let volume = plan.volumes(at: progress)
                let oldTime = plan.cueOut + progress * plan.length, newTime = plan.cueIn + progress * plan.length * plan.tempo
                if !isOldFaint, volume.outgoing < 0.5 {
                    isOldFaint = true
                    cutsLine = old.isSung(at: oldTime)
                }
                if isNewFaint, volume.incoming >= 0.5 {
                    isNewFaint = false
                    clearAt = newTime
                }
                if volume.outgoing >= 0.35, volume.incoming >= 0.35, old.isSung(at: oldTime), new.isSung(at: newTime) {
                    clash += plan.length / Double(steps)
                }
            }
            let hidesEntry = new.singing?.contains { $0.lowerBound >= plan.cueIn && $0.lowerBound < clearAt } ?? false
            cost = clash * 4 + (cutsLine ? 6 : 0) + (hidesEntry ? 4 : 0)
        }
    }
}
