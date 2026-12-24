import Foundation

struct EqualizerPreset: Hashable, Identifiable {
    let name: String
    /// In dB, one per entry of `EqualizerSettings.frequencies`.
    let gains: [Double]
    var id: String { name }

    static let all = [
        EqualizerPreset(name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EqualizerPreset(name: "Bass Boost", gains: [6, 5, 4, 2.5, 1, 0, 0, 0, 0, 0]),
        EqualizerPreset(name: "Treble Boost", gains: [0, 0, 0, 0, 0, 1, 2.5, 4, 5, 6]),
        EqualizerPreset(name: "Vocal", gains: [-1.5, -0.5, 0, 1, 2.5, 3.5, 3, 2, 1.5, 1]),
        EqualizerPreset(name: "Acoustic", gains: [3, 2, 1, 1, 1.5, 2, 1.5, 1, 1.5, 1.5]),
        EqualizerPreset(name: "Electronic", gains: [4.5, 3, 1.5, -0.5, 0.5, 2, 2.5, 2.5, 3, 4]),
        EqualizerPreset(name: "Late Night", gains: [-4, -3, -1.5, 0, 1.5, 2, 2, 1, -0.5, -2]),
    ]

    /// Nil when the gains are the listener's own.
    static func matching(_ gains: [Double]) -> EqualizerPreset? {
        all.first { preset in
            preset.gains.count == gains.count && zip(preset.gains, gains).allSatisfy { abs($0 - $1) < 0.05 }
        }
    }
}

/// Gain after a drag: tenths of a dB inside the range, with a light catch at zero.
func draggedGain(_ gain: Double) -> Double {
    let range = EqualizerSettings.gainRange
    let rounded = (min(max(gain, range.lowerBound), range.upperBound) * 10).rounded() / 10
    return abs(rounded) < 0.5 ? 0 : rounded
}

/// The next half dB up or down, for VoiceOver.
func steppedGain(_ gain: Double, up: Bool) -> Double {
    let range = EqualizerSettings.gainRange
    let next = up ? (gain * 2 + 0.01).rounded(.up) / 2 : (gain * 2 - 0.01).rounded(.down) / 2
    return min(max(next, range.lowerBound), range.upperBound)
}

struct ResponsePoint: Hashable, Identifiable {
    let frequency: Double
    let gain: Double
    var id: Double { frequency }
}

/// A smooth line through the bands that never rises or dips past them, and is level outside them.
func responseCurve(_ gains: [Double], frequencies: [Double] = EqualizerSettings.frequencies, steps: Int = 8) -> [ResponsePoint] {
    guard let first = gains.first, let last = gains.last, gains.count == frequencies.count else { return [] }
    // Bands are an octave apart, so they count as evenly spaced. Harmonic mean slopes keep the cubic monotone.
    let slopes = gains.indices.map { index -> Double in
        guard index > 0, index < gains.count - 1 else { return 0 }
        let before = gains[index] - gains[index - 1], after = gains[index + 1] - gains[index]
        return before * after > 0 ? 2 * before * after / (before + after) : 0
    }
    var points = [ResponsePoint(frequency: 20, gain: first)]
    for index in gains.indices.dropLast() {
        for step in 0..<steps {
            let t = Double(step) / Double(steps), t2 = t * t, t3 = t2 * t
            let start = (2 * t3 - 3 * t2 + 1) * gains[index] + (t3 - 2 * t2 + t) * slopes[index]
            let end = (3 * t2 - 2 * t3) * gains[index + 1] + (t3 - t2) * slopes[index + 1]
            points.append(ResponsePoint(frequency: frequencies[index] * pow(frequencies[index + 1] / frequencies[index], t), gain: start + end))
        }
    }
    return points + [ResponsePoint(frequency: frequencies[frequencies.count - 1], gain: last), ResponsePoint(frequency: 20_000, gain: last)]
}

/// "250", "1K".
func frequencyLabel(_ frequency: Double) -> String {
    frequency < 1_000 ? "\(Int(frequency))" : "\(Int(frequency / 1_000))K"
}

/// "+3.5", "0".
func gainLabel(_ gain: Double) -> String {
    gain.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))
}
