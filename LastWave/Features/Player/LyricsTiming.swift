import Foundation

/// Which lyrics are being sung, and how much of each word.
enum LyricsTiming {
    struct Current: Equatable, Sendable {
        /// The line the panel follows; background vocals never move it.
        var focus: Int?
        /// Lines shown at full strength: all that overlap now, or the last one during a gap.
        var lit: Set<Int> = []
    }

    static func current(in lines: [LyricLine], at time: TimeInterval) -> Current {
        var current = Current()
        for line in lines where line.start <= time {
            if line.role != .background { current.focus = line.id }
            if time < line.end { current.lit.insert(line.id) }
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
