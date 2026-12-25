import Foundation

/// Which lyrics are being sung, and how much of each word.
enum LyricsTiming {
    struct Current: Equatable, Sendable {
        /// The line the panel follows; background vocals never move it.
        var focus: Int?
        /// Lines shown at full strength: all that overlap now, or the last one during a gap.
        var lit: Set<Int> = []
    }

    /// With a `lead`, the focus moves on that many seconds early, but never before half of the pause is over.
    static func current(in lines: [LyricLine], at time: TimeInterval, lead: TimeInterval = 0) -> Current {
        var current = Current()
        var sungUntil: TimeInterval = 0
        for line in lines {
            if line.role != .background {
                if line.start - min(lead, max(0, line.start - sungUntil) / 2) <= time { current.focus = line.id }
                sungUntil = max(sungUntil, line.end)
            }
            if line.start <= time, time < line.end { current.lit.insert(line.id) }
        }
        if current.lit.isEmpty, let focus = current.focus { current.lit = [focus] }
        return current
    }

    /// 0 before `start`, 1 from `end` on.
    static func fill(from start: TimeInterval, to end: TimeInterval, at time: TimeInterval) -> Double {
        if time < start { return 0 }
        if time >= end { return 1 }
        return (time - start) / (end - start)
    }

    /// How much a word lifts its letters: rises as it starts, and settles after it ends.
    static func swell(from start: TimeInterval, to end: TimeInterval, at time: TimeInterval) -> Double {
        eased((time - start) / 0.1) * (1 - eased((time - end) / 0.28))
    }

    /// Height of the wave `distance` away from the letter being sung, from 1 to 0 at a distance of 1.
    static func wave(at distance: Double) -> Double {
        guard abs(distance) < 1 else { return 0 }
        let height = cos(distance * .pi / 2)
        return height * height
    }

    static func eased(_ share: Double) -> Double {
        let share = min(1, max(0, share))
        return share * share * (3 - 2 * share)
    }

    /// The words to sweep. A line without word times gets one quick sweep as it begins.
    static func sweep(of line: LyricLine) -> [LyricWord] {
        guard line.words.isEmpty else { return line.words }
        let pieces = line.text.split(separator: " ")
        let letters = max(1, pieces.reduce(0) { $0 + $1.count })
        let length = min(0.9, max(0, line.end - line.start) * 0.5)
        var start = line.start
        return pieces.map { piece in
            let end = start + length * Double(piece.count) / Double(letters)
            defer { start = end }
            return LyricWord(text: String(piece), start: start, end: end)
        }
    }

    /// False for scripts whose letters are joined: moving them one by one would tear a word apart.
    static func lettersStandAlone(in text: String) -> Bool {
        // Hebrew is fine; Arabic, Syriac, N'Ko, the scripts of India up to Sinhala, Mongolian and Arabic's later forms are not.
        !text.unicodeScalars.contains {
            switch $0.value {
            case 0x0600...0x07FF, 0x0840...0x0DFF, 0x1800...0x18AF, 0xFB50...0xFDFF, 0xFE70...0xFEFC: true
            default: false
            }
        }
    }

    /// Adds an empty line for every silence of `minimum` seconds or more, the intro included. IDs become positions in the new list.
    static func addingInterludes(to lines: [LyricLine], minimum: TimeInterval = 5) -> [LyricLine] {
        var result: [LyricLine] = []
        var sungUntil: TimeInterval = 0
        for line in lines {
            if line.start - sungUntil >= minimum {
                result.append(LyricLine(id: result.count, text: "", start: sungUntil, end: line.start))
            }
            var line = line
            line.id = result.count
            result.append(line)
            sungUntil = max(sungUntil, line.end, line.start)
        }
        return result
    }
}
