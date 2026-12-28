import Foundation

/// Chooses how two songs meet. They are matched beat to beat only when both beats are certain and the tempos close;
/// anything else gets a fade that suits the way the old song ends, since a wrong match sounds worse than a clean fade.
/// Like Apple Music's Automix it listens to energy as well as tempo: quiet intros are cued past, quiet outros are
/// not mixed over, the bass hand-over moves to dodge a singer or a loud ending, and songs that fit really well
/// (close tempos, friendly keys, steady beats) get a longer, more musical blend.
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
    static let largestStretch = 0.16

    private let old: Song
    private let new: Song
    private let intensity: AutomixIntensity
    private let isAutomatic: Bool
    /// Where the old song really ends and the new one really starts, without silence or a quiet tail/intro.
    private let end: TimeInterval
    private let start: TimeInterval
    /// Beats that are certain.
    private let oldGrid: BeatGrid?
    private let newGrid: BeatGrid?

    /// Nil for jingles and other short pieces.
    static func plan(from old: Song, to new: Song, style: MixStyle) -> MixPlan? {
        guard old.duration >= shortest, new.duration >= shortest else { return nil }
        var intensity = AutomixIntensity.balanced
        var isAutomatic = false
        if case .automatic(_, _, let chosen) = style { intensity = chosen; isAutomatic = true }
        let planner = MixPlanner(old: old, new: new, intensity: intensity, isAutomatic: isAutomatic)
        let (chosen, outcome) = planner.choose(style)
        var plan = chosen
        plan.notes = MixNotes(
            oldBPM: planner.oldGrid?.bpm ?? old.analysis?.grid?.bpm, newBPM: planner.newGrid?.bpm ?? new.analysis?.grid?.bpm,
            oldKey: old.analysis?.key, newKey: new.analysis?.key,
            oldConfidence: old.analysis?.grid?.confidence, newConfidence: new.analysis?.grid?.confidence, outcome: outcome
        )
        return plan
    }

    private func choose(_ style: MixStyle) -> (MixPlan, MixNotes.Outcome) {
        switch style {
        case .fade(let length): return (fade(over: length, shape: .equalPower), .crossfade)
        case .automatic(let length, let matchesBeats, _):
            guard matchesBeats else { return (fade(length), .beatsOff) }
            let match = beatMatch(length)
            return (match.plan ?? onTheOne(fade(length), keepsLength: length != nil), match.outcome)
        }
    }

    /// Speed at which the new song keeps time with the old one. Half and double time count as the same tempo.
    static func tempo(from old: Double, to new: Double) -> Double {
        [0.5, 1, 2].map { old / (new * $0) }.min { abs($0 - 1) < abs($1 - 1) } ?? 1
    }

    private init(old: Song, new: Song, intensity: AutomixIntensity, isAutomatic: Bool) {
        self.old = old
        self.new = new
        self.intensity = intensity
        self.isAutomatic = isAutomatic
        var end = min(max(old.analysis?.audible?.upperBound ?? old.duration, old.duration - 20), old.duration)
        var start = min(max(new.analysis?.audible?.lowerBound ?? 0, 0), 10)
        if isAutomatic {
            // Do not spend the mix on a quiet outro tail or a whisper-quiet intro: cue to where
            // each song is properly under way, within reason for the chosen intensity.
            if let loud = old.analysis?.lastLoud(before: end), end - loud > 1, end - loud <= 8 { end = loud }
            let skipCap: TimeInterval = switch intensity { case .subtle: 4; case .balanced: 8; case .dj: 12 }
            if let loud = new.analysis?.firstLoud(after: start), loud - start > 1 {
                start = min(loud, start + skipCap)
            }
        }
        self.end = end
        self.start = start
        oldGrid = old.analysis?.grid.flatMap { $0.confidence >= intensity.certainty ? $0 : nil }
        newGrid = new.analysis?.grid.flatMap { $0.confidence >= intensity.certainty ? $0 : nil }
    }

    // MARK: Beat to beat

    /// `wanted` seconds become the nearest number of bars that musicians count in. Without a wanted
    /// length, how long the blend runs depends on how well the songs fit: an excellent fit (tempos
    /// within 1.5%, certain beats, friendly keys) earns up to 12 bars balanced / 16 as DJ, a merely
    /// good fit 8, clashing keys hardly meet at all.
    private func beatMatch(_ wanted: TimeInterval?) -> (plan: MixPlan?, outcome: MixNotes.Outcome) {
        guard let ending = old.analysis, let opening = new.analysis else { return (nil, .unheard) }
        guard let oldGrid, let newGrid else { return (nil, .noBeat) }
        let tempo = Self.tempo(from: oldGrid.bpm, to: newGrid.bpm)
        guard abs(tempo - 1) <= intensity.largestStretch else { return (nil, .temposApart) }

        let bar = oldGrid.bar
        let clash = if let first = ending.key, let second = opening.key { first.clashes(with: second) } else { false }
        let excellent = abs(tempo - 1) <= 0.03 && oldGrid.confidence >= 0.55 && newGrid.confidence >= 0.55 && !clash
        var capBars = intensity.longestBars
        if !excellent { let cap = switch intensity { case .subtle: 8; case .balanced: 12; case .dj: 24 }; capBars = min(capBars, cap) }
        if clash { capBars = min(capBars, intensity == .subtle ? 4 : 8) }
        let choices: [Int] = if let wanted {
            [[2, 4, 8, 12, 16, 24, 32].min { abs(Double($0) * bar - wanted) < abs(Double($1) * bar - wanted) } ?? 8]
        } else {
            [capBars, 24, 16, 12, 8, 4, 2].filter { $0 <= capBars && Double($0) * bar <= intensity.longestSeconds }
                .reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        }
        let clashAllowance: Double = switch intensity { case .subtle: 1; case .balanced: 3; case .dj: 5 }
        let furthestBack = switch intensity { case .subtle: 6; case .balanced: 12; case .dj: 16 }
        var best: (plan: MixPlan, bars: Int, score: Double)?
        for bars in choices {
            let length = Double(bars) * bar
            let latest = oldGrid.downbeat(atOrBefore: end - length)
            // Leaving a little before the end is worth it when a quieter part begins there.
            for back in 0...furthestBack {
                let cueOut = latest - Double(back) * bar
                guard cueOut >= ending.range.lowerBound, cueOut >= old.duration * 0.35 else { break }
                for cueIn in entries(newGrid, opening, span: length * tempo) {
                    let handOver = handOver(cueOut: cueOut, cueIn: cueIn, length: length, tempo: tempo)
                    let plan = MixPlan(
                        cueOut: cueOut, cueIn: cueIn, length: length, shape: .bassSwap, tempo: tempo,
                        bassSwap: (handOver.at, oldGrid.beat), fadeBias: handOver.bias, bassDepth: intensity.bassDepth,
                        glideSeconds: min(max(4 + abs(tempo - 1) * 90, 4), 11),
                        echoAmount: isAutomatic ? intensity.echo : 0, echoSeconds: oldGrid.beat * 0.75
                    )
                    let voices = Voices(plan, old: old, new: new)
                    guard wanted != nil || voices.clash <= clashAllowance else { continue }
                    let leaves = rise(in: ending, at: cueOut, within: bar / 4, onlyUp: false)
                    let arrives = rise(in: opening, at: cueIn + length * tempo, within: bar / 4, onlyUp: true)
                    let skipped: Double = max(0, cueIn - opening.range.lowerBound) / bar * 0.75
                    let early: Double = Double(back) * 0.6
                    let short: Double = wanted == nil ? (Double(capBars) / Double(bars) - 1) * 6 : 0
                    let score = leaves + arrives - early - short - voices.cost - skipped
                        + harmony(ending.key, opening.key) + energyScore(cueOut: cueOut, cueIn: cueIn, length: length, tempo: tempo)
                    if score > (best?.score ?? -Double.infinity) { best = (plan, bars, score) }
                }
            }
        }
        guard let best else { return (nil, .noFit) }
        return (best.plan, .matched(bars: best.bars))
    }

    /// Friendly keys may overlap longer; the same key best of all.
    private func harmony(_ first: SongKey?, _ second: SongKey?) -> Double {
        guard let first, let second else { return 0 }
        if first == second { return 2 }
        let steps = abs(first.number - second.number)
        return min(steps, 12 - steps) <= 1 ? 1 : 0
    }

    /// Energy continuity: leaving on a drop and arriving at full tilt sounds like a DJ; two songs
    /// both at full tilt for the whole blend sounds like a pile-up, and a big loudness step jars.
    private func energyScore(cueOut: TimeInterval, cueIn: TimeInterval, length: TimeInterval, tempo: Double) -> Double {
        guard let oldMean = old.analysis?.meanEnergy(in: cueOut...(cueOut + length)),
              let newMean = new.analysis?.meanEnergy(in: cueIn...(cueIn + length * tempo)) else { return 0 }
        var score = -min(abs(oldMean - newMean), 18) / 6
        if oldMean > -4, newMean > -4 { score -= 1.5 }
        if let before = old.analysis?.meanEnergy(in: max(cueOut - length / 2, 0)...cueOut) {
            score += min(max(before - oldMean, 0), 12) / 6
        }
        if let after = new.analysis?.meanEnergy(in: (cueIn + length * tempo)...(cueIn + length * tempo + length / 2)) {
            score += min(max(after - newMean, 0), 12) / 6
        }
        return score
    }

    /// Where the bass changes hands, and how the volumes lean. A singer still finishing a line or a
    /// loud outro holds the old song up longer; the new singer starting early or a loud intro brings
    /// the hand-over forward. Subtle barely moves it, DJ moves it furthest.
    private func handOver(cueOut: TimeInterval, cueIn: TimeInterval, length: TimeInterval, tempo: Double) -> (at: Double, bias: Double) {
        guard isAutomatic else { return (0.5, 0.5) }
        let freedom = intensity.swapFreedom
        var at = 0.5
        if old.isSung(in: (cueOut + length / 2)...(cueOut + length)) { at += freedom * 0.7 }
        if new.isSung(in: cueIn...(cueIn + length * tempo / 2)) { at -= freedom * 0.7 }
        if let outro = old.analysis?.meanEnergy(in: (cueOut + length / 2)...(cueOut + length)) {
            if outro > -5 { at += freedom * 0.4 } else if outro < -14 { at -= freedom * 0.4 }
        }
        if let intro = new.analysis?.meanEnergy(in: cueIn...(cueIn + length * tempo / 2)) {
            if intro > -5 { at -= freedom * 0.4 } else if intro < -14 { at += freedom * 0.4 }
        }
        at = min(max(at, 0.5 - freedom), 0.5 + freedom)
        return (at, 0.5 + (at - 0.5) * 0.6)
    }

    /// The first bar, a later one from which a drop or chorus lands right as the mix ends, or the
    /// first bar where a quiet intro is properly under way.
    private func entries(_ grid: BeatGrid, _ opening: SongAnalysis, span: TimeInterval) -> [TimeInterval] {
        let first = grid.downbeat(atOrAfter: start)
        let drops = opening.sections.filter { $0.rise > 0 }.map { grid.downbeat(atOrBefore: $0.time - span + grid.bar / 4) }
        var candidates = [first] + drops.filter { $0 > first && $0 <= first + 8 * grid.bar }
        if let loud = opening.firstLoud(after: first) {
            let entry = grid.downbeat(atOrAfter: loud)
            if entry > first, entry <= first + 8 * grid.bar { candidates.append(entry) }
        }
        if let intro = opening.energy(at: first), intro < -9 {
            candidates += [first + 2 * grid.bar, first + 4 * grid.bar]
        }
        return candidates.reduce(into: [TimeInterval]()) { result, entry in
            if entry >= 0, entry + span <= opening.range.upperBound, !result.contains(entry) { result.append(entry) }
        }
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
        let cueOut = end - length
        let handOver = shape == .bassSwap
            ? handOver(cueOut: cueOut, cueIn: start, length: length, tempo: 1) : (at: 0.5, bias: 0.5)
        return MixPlan(
            cueOut: cueOut, cueIn: start, length: length, shape: shape,
            bassSwap: shape == .bassSwap ? (handOver.at, 1.5) : nil,
            fadeBias: handOver.bias, bassDepth: intensity.bassDepth,
            echoAmount: isAutomatic && shape != .holdOutgoing ? intensity.echo : 0,
            echoSeconds: (oldGrid?.beat ?? 0.5) * 0.75
        )
    }

    private func fade(_ wanted: TimeInterval?) -> MixPlan {
        if let wanted {
            return fade(over: wanted, shape: old.analysis?.ending == .cold ? .holdOutgoing : wanted >= 5 ? .bassSwap : .equalPower)
        }
        var length: TimeInterval = switch intensity { case .subtle: 6; case .balanced: 10; case .dj: 14 }
        var shape = MixPlan.Shape.equalPower
        switch old.analysis?.ending {
        case nil: length = switch intensity { case .subtle: 8; case .balanced: 12; case .dj: 16 }
        case .fadeOut(let from):
            let cap: TimeInterval = switch intensity { case .subtle: 10; case .balanced: 16; case .dj: 24 }
            length = min(max(end - from, 6), cap)
        case .cold:
            // The last hit stays audible, and the new song takes over as it stops.
            shape = .holdOutgoing
            length = new.analysis?.startsCold == true ? 0.5 : 2
        case .natural: break
        }
        // A quiet outro can be left sooner; a loud one is heard out a little longer.
        if shape == .equalPower, let outro = old.analysis?.meanEnergy(in: (end - length)...end) {
            if outro < -14 { length = max(3, length - 2) } else if outro > -4 { length += 2 }
        }
        // Wait for the singer: a line that is still running would be turned down in the middle of a word.
        if shape != .holdOutgoing {
            let cueOut = end - length
            if let line = old.singing?.filter({ $0.lowerBound < cueOut + length * 0.75 && $0.upperBound > cueOut }).map(\.upperBound).max() {
                length = end - min(line, end - 3)
            }
        }
        // Nor should the new singer start while the new song is still faint.
        if let line = new.singing?.first(where: { $0.upperBound > start })?.lowerBound, line < start + length / 2 {
            length = min(max(3, (line - start) * 2), length)
        }
        if length > 6, old.isSung(in: (end - length)...end), new.isSung(in: start...(start + length)) { length = 6 }

        return fade(over: length, shape: shape == .equalPower && length >= 5 ? .bassSwap : shape)
    }

    /// Even at another tempo, the first bar of the new song should land on one of the old song.
    private func onTheOne(_ plan: MixPlan, keepsLength: Bool) -> MixPlan {
        guard let oldGrid, let newGrid, plan.shape != .holdOutgoing else { return plan }
        let entry = newGrid.downbeat(atOrAfter: plan.cueIn) - plan.cueIn
        var moved = plan
        if keepsLength {
            moved.cueOut = oldGrid.downbeat(atOrBefore: plan.cueOut + entry) - entry
        } else {
            moved.cueOut = oldGrid.downbeat(atOrAfter: plan.cueOut + entry) - entry
            moved.length = plan.cueOut + plan.length - moved.cueOut
        }
        return moved.length >= 3 && moved.cueOut > 0 ? moved : plan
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
