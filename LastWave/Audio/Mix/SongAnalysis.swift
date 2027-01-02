import Accelerate
import Foundation

/// A steady beat fitted to a stretch of a song. Times are in seconds from the start of the song.
struct BeatGrid: Equatable, Sendable {
    var bpm: Double
    /// Start of one bar; all others are whole bars away.
    var downbeat: TimeInterval
    /// 0 to 1: how many beats land on something audible.
    var confidence: Double

    var beat: TimeInterval { 60 / bpm }
    var bar: TimeInterval { beat * 4 }

    func downbeat(atOrAfter time: TimeInterval) -> TimeInterval { downbeat + ((time - downbeat) / bar - 1e-9).rounded(.up) * bar }
    func downbeat(atOrBefore time: TimeInterval) -> TimeInterval { downbeat + ((time - downbeat) / bar + 1e-9).rounded(.down) * bar }
}

/// Place on the wheel of keys: neighbours sound good together.
struct SongKey: Equatable, Sendable {
    /// 1 to 12.
    var number: Int
    var isMinor: Bool

    /// `tonic` counts semitones up from C.
    init(tonic: Int, isMinor: Bool) {
        // A minor key sits with the major key three semitones above it.
        number = ((tonic + (isMinor ? 3 : 0)) * 7 + 7) % 12 + 1
        self.isMinor = isMinor
    }

    /// For example "A minor".
    var name: String {
        let tonics = isMinor
            ? ["A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯"] : ["B", "F♯", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E"]
        return "\(tonics[number - 1]) \(isMinor ? "minor" : "major")"
    }

    func clashes(with other: SongKey) -> Bool {
        let steps = abs(number - other.number)
        // A key and its parallel, C major and C minor for example, are three steps apart and still get along.
        return min(steps, 12 - steps) > (isMinor == other.isMinor ? 2 : 3)
    }
}

/// What is known about the beginning or the end of a song.
struct SongAnalysis: Equatable, Sendable {
    enum Ending: Equatable, Sendable {
        case fadeOut(from: TimeInterval)
        /// Full level until it stops.
        case cold
        case natural
    }

    /// A bar in which a new section begins.
    struct Section: Equatable, Sendable {
        var time: TimeInterval
        /// How much louder it is than what came before, in dB.
        var rise: Double
    }

    var range: ClosedRange<TimeInterval>
    var grid: BeatGrid?
    var key: SongKey?
    /// First and last moment that is not silence.
    var audible: ClosedRange<TimeInterval>?
    var ending = Ending.natural
    var startsCold = false
    var sections: [Section] = []
    /// Loudness every half second, in dB below the song's usual level (0 is full tilt, -20 is a whisper).
    /// `energyStart` is when the first value begins. Empty when nobody listened.
    var energy: [Double] = []
    var energyStart: TimeInterval = 0
    /// Gated RMS loudness of the heard stretch, in dBFS (0 is full scale).
    /// Absolute, unlike `energy`, so songs can be level-matched. Nil when silent.
    var integratedLoudness: Double? = nil

    /// How loud the song is there, or nil when nobody listened.
    func energy(at time: TimeInterval) -> Double? {
        guard !energy.isEmpty else { return nil }
        let index = Int((time - energyStart) * 2)
        return energy.indices.contains(index) ? energy[index] : nil
    }

    /// Mean loudness over a stretch, in dB below usual; nil without a profile or overlap.
    func meanEnergy(in range: ClosedRange<TimeInterval>) -> Double? {
        guard !energy.isEmpty else { return nil }
        let values = energy.indices.compactMap { index -> Double? in
            let time = energyStart + Double(index) / 2
            return range.contains(time) ? energy[index] : nil
        }
        guard !values.isEmpty else { return nil }
        return 10 * log10(values.reduce(0) { $0 + pow(10, $1 / 10) } / Double(values.count) + 1e-12)
    }

    /// First moment at or after `time` where the song is properly under way (within `within` dB of
    /// usual, and stays there for a second), for skipping quiet intros. Nil if it never gets there.
    func firstLoud(after time: TimeInterval, within: Double = 9) -> TimeInterval? {
        guard !energy.isEmpty else { return nil }
        for index in energy.indices {
            let at = energyStart + Double(index) / 2
            guard at >= time else { continue }
            let next = energy[min(index + 2, energy.count - 1)]
            if energy[index] >= -within, next >= -within - 3 { return at }
        }
        return nil
    }

    /// Last moment at or before `time` where the song is still properly under way, for not
    /// spending a mix on a quiet outro tail.
    func lastLoud(before time: TimeInterval, within: Double = 12) -> TimeInterval? {
        guard !energy.isEmpty else { return nil }
        for index in energy.indices.reversed() {
            let at = energyStart + Double(index) / 2
            guard at <= time, energy[index] >= -within else { continue }
            return at + 0.5
        }
        return nil
    }
}

/// Finds tempo, bars, key and level in decoded sound.
enum SongAnalyzer {
    /// What `analyze` expects, enough for beats and harmony.
    static let sampleRate = 11_025.0

    private static let frame = 512
    private static let hop = 128
    private static let framesPerSecond = sampleRate / Double(hop)

    /// `start` is where the samples begin in the song.
    static func analyze(_ samples: [Float], from start: TimeInterval) -> SongAnalysis? {
        guard samples.count >= frame, let onsets = Onsets(samples) else { return nil }
        let level = Level(onsets.level)
        func time(_ index: Int) -> TimeInterval { start + Double(index * hop + frame / 2) / sampleRate }
        var analysis = SongAnalysis(range: start...(start + Double(samples.count) / sampleRate))
        if let first = level.first, let last = level.last { analysis.audible = time(first)...time(last) }
        analysis.energy = energyProfile(onsets.level)
        analysis.integratedLoudness = integratedLoudness(of: samples)
        analysis.energyStart = start
        analysis.startsCold = level.startsCold
        analysis.ending = level.fadeStart.map { .fadeOut(from: time($0)) } ?? (level.endsCold ? .cold : .natural)
        // Less is not enough for a tempo.
        guard Double(samples.count) >= sampleRate * 6, !Task.isCancelled else { return analysis }
        // A hit shows when it enters the end of a frame, not its middle.
        analysis.grid = grid(of: onsets).map { grid in
            BeatGrid(bpm: grid.bpm, downbeat: start + (grid.downbeat * Double(hop) + Double(frame) * 7 / 8) / sampleRate, confidence: grid.confidence)
        }
        analysis.key = key(of: samples)
        if let grid = analysis.grid { analysis.sections = sections(on: grid, level: onsets.level, first: time(0), last: time(onsets.level.count - 1)) }
        return analysis
    }

    /// RMS loudness in dBFS over half-second blocks, ignoring silence and
    /// blocks far below the loudest (intros, breakdowns), so one quiet
    /// passage does not make the whole song count as quiet.
    private static func integratedLoudness(of samples: [Float]) -> Double? {
        let block = max(1, Int(sampleRate / 2))
        var powers: [Double] = []
        for offset in stride(from: 0, to: samples.count, by: block) {
            let part = samples[offset..<min(offset + block, samples.count)]
            guard part.count >= block / 2 else { continue }
            powers.append(Double(vDSP.meanSquare(part)))
        }
        guard let loudest = powers.max(), loudest > 1e-9 else { return nil }
        // Gate: keep blocks within 20 dB of the loudest block's power.
        let kept = powers.filter { $0 >= loudest / 100 }
        guard !kept.isEmpty else { return nil }
        let mean = kept.reduce(0, +) / Double(kept.count)
        return 10 * log10(mean + 1e-12)
    }

    /// Half-second loudness in dB below the usual (90th percentile) level.
    private static func energyProfile(_ level: [Double]) -> [Double] {
        guard !level.isEmpty else { return [] }
        let bin = max(1, Int(framesPerSecond / 2))
        let means = stride(from: 0, to: level.count, by: bin).map { offset -> Double in
            let part = level[offset..<min(offset + bin, level.count)]
            return 10 * log10(part.reduce(0) { $0 + pow(10, $1 / 10) } / Double(part.count) + 1e-12)
        }
        // Usual is a loud half second, not a loud frame, so full-tilt passages read near zero.
        let sorted = means.sorted()
        let usual = sorted[min(means.count * 9 / 10, means.count - 1)]
        return means.map { min(max($0 - usual, -45), 3) }
    }

    // MARK: Beats

    /// What changes from frame to frame.
    private struct Onsets {
        var novelty: [Double] = []
        var kicks: [Double] = []
        /// In dB.
        var level: [Double] = []

        init?(_ samples: [Float]) {
            guard let spectrum = Spectrum(size: SongAnalyzer.frame) else { return nil }
            let half = SongAnalyzer.frame / 2
            let kickBins = 1...max(1, Int(150 * Double(SongAnalyzer.frame) / SongAnalyzer.sampleRate))
            var before = [Float](repeating: 0, count: half)
            var kickBefore = 0.0
            for offset in stride(from: 0, through: samples.count - SongAnalyzer.frame, by: SongAnalyzer.hop) {
                let part = samples[offset..<offset + SongAnalyzer.frame]
                level.append(10 * log10(Double(vDSP.meanSquare(part)) + 1e-12))
                let sizes = spectrum.magnitudes(of: part)
                let loudness = vForce.log(vDSP.add(1, vDSP.multiply(1_000, sizes)))
                var rise = 0.0
                for bin in 1..<half where loudness[bin] > before[bin] { rise += Double(loudness[bin] - before[bin]) }
                // Linear energy: in the log a snare's noise rises as much down there as a kick.
                let kick = kickBins.reduce(0.0) { $0 + Double(sizes[$1] * sizes[$1]) }
                novelty.append(offset == 0 ? 0 : rise)
                kicks.append(max(0, kick - kickBefore))
                before = loudness
                kickBefore = kick
            }
            novelty = Self.withoutMean(novelty)
            kicks = Self.withoutMean(kicks)
        }

        /// So that long loud passages don't read as hits.
        private static func withoutMean(_ values: [Double], radius: Int = 16) -> [Double] {
            var sum = 0.0, low = 0, high = -1
            return values.indices.map { index in
                while high < min(values.count - 1, index + radius) { high += 1; sum += values[high] }
                while low < index - radius { sum -= values[low]; low += 1 }
                return max(0, values[index] - sum / Double(high - low + 1))
            }
        }
    }

    /// `downbeat` in frames.
    private static func grid(of onsets: Onsets) -> (bpm: Double, downbeat: Double, confidence: Double)? {
        let novelty = onsets.novelty
        guard let coarse = roughPeriod(novelty, onsets.kicks) else { return nil }
        let period = (-30...30).map { coarse * (1 + Double($0) / 1_000) }.max { score(novelty, $0) < score(novelty, $1) } ?? coarse
        let count = novelty.count
        let beats = Array(stride(from: phase(novelty, period, 0..<count).phase, to: Double(count - 1), by: period))
        guard beats.count >= 16 else { return nil }

        let loud = novelty.sorted()[min(count * 9 / 10, count - 1)]
        guard loud > 0 else { return nil }
        let hits = Double(beats.count { peak(novelty, near: $0) > loud }) / Double(beats.count)
        // Even random hits meet some 30 % of any grid.
        var confidence = min(max((hits - 0.25) / 0.55, 0), 1)
        let drift = (phase(novelty, period, 0..<count / 2).phase - phase(novelty, period, count / 2..<count).phase).remainder(dividingBy: period)
        if abs(drift) > period * 0.08 { confidence /= 1.5 }

        // The beat with the most kick starts the bar.
        var kicks = [0.0, 0, 0, 0]
        for (index, beat) in beats.enumerated() { kicks[index % 4] += peak(onsets.kicks, near: beat) }
        let first = kicks.indices.max { kicks[$0] < kicks[$1] } ?? 0
        return (60 * framesPerSecond / period, beats[first], confidence)
    }

    /// Strongest repetition between 70 and 180 beats a minute, leaning towards 120.
    private static func roughPeriod(_ novelty: [Double], _ kicks: [Double]) -> Double? {
        let lags = Int(60 * framesPerSecond / 180)...Int((60 * framesPerSecond / 70).rounded(.up))
        guard lags.upperBound + 2 < novelty.count, novelty.contains(where: { $0 > 0 }) else { return nil }
        // Kicks count as much as everything else: a hi-hat between the beats would make one and a half beats look like one.
        let voices = [widened(novelty), widened(kicks)].filter { vDSP.sumOfSquares($0) > 0 }
        func strength(_ lag: Int) -> Double {
            let count = novelty.count - lag
            let octaves = log2(60 * framesPerSecond / Double(lag) / 120)
            let likeness = voices.reduce(0.0) { sum, voice in
                sum + vDSP.dot(voice[0..<count], voice[lag..<lag + count]) / Double(count) / vDSP.meanSquare(voice)
            }
            return likeness * exp(-0.5 * octaves * octaves)
        }
        let strengths = (lags.lowerBound - 1...lags.upperBound + 1).map(strength)
        guard let best = strengths.indices.dropFirst().dropLast().max(by: { strengths[$0] < strengths[$1] }), strengths[best] > 0 else { return nil }
        // The top of the parabola through the best lag and its neighbours.
        let (left, right) = (strengths[best - 1], strengths[best + 1])
        let bend = left - 2 * strengths[best] + right
        return Double(lags.lowerBound - 1 + best) + (bend == 0 ? 0 : min(max((left - right) / (2 * bend), -0.5), 0.5))
    }

    /// Hits a little wider, for beats that fall between two frames.
    private static func widened(_ values: [Double]) -> [Double] {
        values.indices.map { index in
            let before = index > 0 ? values[index - 1] : 0, after = index + 1 < values.count ? values[index + 1] : 0
            return (before + 2 * values[index] + after) / 4
        }
    }

    private static func score(_ novelty: [Double], _ period: Double) -> Double { phase(novelty, period, 0..<novelty.count).score }

    /// Where within one period the beats collect the most.
    private static func phase(_ novelty: [Double], _ period: Double, _ range: Range<Int>) -> (phase: Double, score: Double) {
        var best = (phase: 0.0, score: -1.0)
        for offset in stride(from: 0, to: period, by: 0.5) {
            var sum = 0.0, count = 0.0
            for place in stride(from: Double(range.lowerBound) + offset, to: Double(range.upperBound - 1), by: period) {
                let index = Int(place), part = place - Double(index)
                sum += novelty[index] * (1 - part) + novelty[index + 1] * part
                count += 1
            }
            if count > 0, sum / count > best.score { best = ((Double(range.lowerBound) + offset).truncatingRemainder(dividingBy: period), sum / count) }
        }
        return best
    }

    private static func peak(_ values: [Double], near place: Double) -> Double {
        let index = Int(place.rounded())
        return values[max(0, index - 1)...min(values.count - 1, max(0, index + 1))].max() ?? 0
    }

    /// Bars where the next four are clearly louder or quieter than the last four.
    private static func sections(on grid: BeatGrid, level: [Double], first: TimeInterval, last: TimeInterval) -> [SongAnalysis.Section] {
        let bars = Array(stride(from: grid.downbeat(atOrAfter: first), through: last - grid.bar, by: grid.bar))
        let levels = bars.map { bar in
            let start = min(max(Int((bar - first) * framesPerSecond), 0), level.count - 1)
            let end = min(max(Int((bar + grid.bar - first) * framesPerSecond), start + 1), level.count)
            return 10 * log10(level[start..<end].reduce(0) { $0 + pow(10, $1 / 10) } / Double(end - start) + 1e-12)
        }
        guard bars.count >= 8 else { return [] }
        return (4...bars.count - 4).compactMap { index in
            let rise = (levels[index..<index + 4].reduce(0, +) - levels[index - 4..<index].reduce(0, +)) / 4
            return abs(rise) >= 2 ? .init(time: bars[index], rise: rise) : nil
        }
    }

    // MARK: Key

    // How strongly each interval above the tonic is heard, after Krumhansl and Kessler.
    private static let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    private static let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    /// Nil when no key stands out.
    private static func key(of samples: [Float]) -> SongKey? {
        let size = 4_096
        guard let spectrum = Spectrum(size: size) else { return nil }
        let pitches = (0..<size / 2).map { bin -> Int? in
            let frequency = Double(bin) * sampleRate / Double(size)
            return (65...2_100).contains(frequency) ? (Int((12 * log2(frequency / 440)).rounded()) + 9 + 120) % 12 : nil
        }
        var chroma = [Double](repeating: 0, count: 12)
        for offset in stride(from: 0, through: samples.count - size, by: size / 2) {
            var part = [Double](repeating: 0, count: 12)
            for (bin, value) in spectrum.magnitudes(of: samples[offset..<offset + size]).enumerated() {
                if let pitch = pitches[bin] { part[pitch] += Double(value) }
            }
            let total = part.reduce(0, +)
            if total > 1e-3 { for pitch in 0..<12 { chroma[pitch] += part[pitch] / total } }
        }
        guard chroma.contains(where: { $0 > 0 }) else { return nil }
        let rated = (0..<12).flatMap { tonic in
            [(false, major), (true, minor)].map { isMinor, profile in
                (key: SongKey(tonic: tonic, isMinor: isMinor), score: likeness(chroma, (0..<12).map { profile[($0 - tonic + 12) % 12] }))
            }
        }.sorted { $0.score > $1.score }
        // A key and its relative mix the same, so only another number competes.
        guard let best = rated.first, best.score >= 0.45, let rival = rated.first(where: { $0.key.number != best.key.number }),
              best.score - rival.score >= 0.05 else { return nil }
        return best.key
    }

    private static func likeness(_ a: [Double], _ b: [Double]) -> Double {
        let x = vDSP.add(-vDSP.mean(a), a), y = vDSP.add(-vDSP.mean(b), b)
        let size = (vDSP.sumOfSquares(x) * vDSP.sumOfSquares(y)).squareRoot()
        return size == 0 ? 0 : vDSP.dot(x, y) / size
    }

    // MARK: Level

    /// Loudness over time, for silence and endings.
    private struct Level {
        let first: Int?
        let last: Int?
        private let smooth: [Double]
        /// Over a whole bar, so that its first beat doesn't look like a way back up.
        private let slow: [Double]
        private let usual: Double
        private static let second = Int(SongAnalyzer.framesPerSecond)

        init(_ raw: [Double]) {
            let sorted = raw.sorted()
            let floor = max(-50, sorted[min(raw.count * 95 / 100, raw.count - 1)] - 35)
            first = raw.firstIndex { $0 >= floor }
            last = raw.lastIndex { $0 >= floor }
            var sums = [0.0]
            for value in raw { sums.append(sums[sums.count - 1] + pow(10, value / 10)) }
            func mean(within reach: Int) -> [Double] {
                raw.indices.map { index in
                    let low = max(0, index - reach), high = min(raw.count, index + reach + 1)
                    return 10 * log10((sums[high] - sums[low]) / Double(high - low) + 1e-12)
                }
            }
            smooth = mean(within: Self.second / 2)
            slow = mean(within: Self.second)
            usual = smooth.sorted()[min(raw.count * 9 / 10, raw.count - 1)]
        }

        var startsCold: Bool {
            guard let first else { return false }
            return smooth[first..<min(smooth.count, first + Self.second * 3 / 2)].contains { $0 >= usual - 6 }
        }

        var endsCold: Bool {
            guard let last else { return false }
            return smooth[max(0, last - Self.second)...last].contains { $0 >= usual - 6 }
        }

        /// Where a steady fade begins, or nil when the song doesn't end with one.
        var fadeStart: Int? {
            guard let last, let start = slow[...last].lastIndex(where: { $0 >= usual - 3 }), last - start >= Self.second * 4,
                  slow[max(start, last - Self.second)] <= usual - 15 else { return nil }
            // A fade only goes down. What climbs back is a quiet passage.
            var lowest = slow[start]
            for value in slow[start...last] {
                if value > lowest + 3 { return nil }
                lowest = min(lowest, value)
            }
            return start
        }
    }
}

/// Sizes of the frequencies in a windowed stretch of sound.
private final class Spectrum {
    private let size: Int
    private let window: [Float]
    private let transform: vDSP.FFT<DSPSplitComplex>

    /// `size` is a power of two.
    init?(size: Int) {
        guard let transform = vDSP.FFT(log2n: vDSP_Length(size.trailingZeroBitCount), radix: .radix2, ofType: DSPSplitComplex.self) else { return nil }
        self.size = size
        self.transform = transform
        window = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(size)) }
    }

    func magnitudes(of samples: ArraySlice<Float>) -> [Float] {
        let half = size / 2
        let shaped = vDSP.multiply(samples, window)
        // Even samples count as the real part, odd ones as the imaginary part.
        var real = stride(from: 0, to: size, by: 2).map { shaped[$0] }
        var imaginary = stride(from: 1, to: size, by: 2).map { shaped[$0] }
        var sizes = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                guard let realStart = real.baseAddress, let imaginaryStart = imaginary.baseAddress else { return }
                var values = DSPSplitComplex(realp: realStart, imagp: imaginaryStart)
                transform.forward(input: values, output: &values)
                // The first value packs the two ends of the spectrum, which nothing here needs.
                realStart[0] = 0
                imaginaryStart[0] = 0
                vDSP.absolute(values, result: &sizes)
            }
        }
        // The transform doubles everything.
        return vDSP.multiply(0.5, sizes)
    }
}
