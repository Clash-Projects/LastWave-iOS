import Foundation

/// LRC text, with or without word times (`[00:10.00]<00:10.00>Hello <00:10.50>world`).
enum LRCParser {
    static func lines(from text: String) -> [LyricLine] {
        var rows: [(start: TimeInterval, body: String)] = []
        var offset = 0.0
        for row in text.split(whereSeparator: \.isNewline).map(String.init) {
            if let match = offsetTag.firstMatch(in: row) {
                offset = (Double(match[1]) ?? 0) / 1_000
                continue
            }
            // A repeated line carries several stamps.
            let body = lineStamp.replacing(in: row, with: "")
            for match in lineStamp.matches(in: row) { rows.append((max(0, seconds(match) + offset), body)) }
        }
        let sorted = rows.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)

        let isBacking = sorted.map { isParenthesised(plain($0.body)) }
        var lines: [LyricLine] = []
        for (index, row) in sorted.enumerated() {
            let text = isBacking[index] ? String(plain(row.body).dropFirst().dropLast()) : plain(row.body)
            guard !text.isEmpty, !isCredit(text) else { continue }
            // A backing row can start while the lead still sings, so it does not end the lead row.
            let next = sorted.indices.dropFirst(index + 1).first { other in
                sorted[other].start > row.start && (isBacking[index] || !isBacking[other])
            }
            let nextStart = next.map { sorted[$0].start }
            let words = self.words(in: row.body, lineStart: row.start, lineEnd: nextStart, isBacking: isBacking[index])
            lines.append(LyricLine(
                id: lines.count,
                text: text,
                start: min(row.start, words.first?.start ?? row.start),
                end: nextStart ?? words.last?.end ?? row.start + 5,
                words: words,
                role: isBacking[index] ? .background : .lead
            ))
        }
        return lines
    }

    /// Writers' credits and "instrumental" notices are never sung, so they would only steal focus.
    static func isCredit(_ text: String) -> Bool {
        credits.contains { $0.isFound(in: text.trimmingCharacters(in: .whitespaces)) }
    }

    private static func words(in body: String, lineStart: TimeInterval, lineEnd: TimeInterval?, isBacking: Bool) -> [LyricWord] {
        let marks = wordStamp.matches(in: body)
        guard let first = marks.first else { return [] }
        var pieces = [(start: min(lineStart, seconds(first)), text: String(body[..<first.range.lowerBound]))]
        for (index, mark) in marks.enumerated() {
            let end = index + 1 < marks.count ? marks[index + 1].range.lowerBound : body.endIndex
            pieces.append((seconds(mark), String(body[mark.range.upperBound..<end])))
        }

        var words: [LyricWord] = []
        var isSeparated = true
        for (index, piece) in pieces.enumerated() {
            let text = piece.text.trimmingCharacters(in: .whitespaces)
            if piece.text.first?.isWhitespace == true { isSeparated = true }
            if !text.isEmpty {
                let end = index + 1 < pieces.count ? pieces[index + 1].start : lineEnd ?? piece.start + 0.8
                words.append(LyricWord(
                    text: text, start: piece.start, end: max(piece.start, end), joinsPrevious: !words.isEmpty && !isSeparated
                ))
                isSeparated = false
            }
            if piece.text.last?.isWhitespace == true { isSeparated = true }
        }
        return isBacking ? withoutParentheses(words) : words
    }

    /// Backing vocals are drawn in their own way and don't need the pair around them.
    static func withoutParentheses(_ words: [LyricWord]) -> [LyricWord] {
        guard !words.isEmpty else { return [] }
        var words = words
        words[0].text = String(words[0].text.drop { $0 == "(" })
        let last = words.count - 1
        if words[last].text.hasSuffix(")") { words[last].text.removeLast() }
        return words.filter { !$0.text.isEmpty }
    }

    private static func plain(_ body: String) -> String {
        spaces.replacing(in: wordStamp.replacing(in: body, with: ""), with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Backing vocals have no mark-up in LRC; by convention the whole row is in one pair of parentheses.
    private static func isParenthesised(_ text: String) -> Bool {
        guard text.count > 2, text.first == "(", text.last == ")" else { return false }
        return !text.dropFirst().dropLast().contains { $0 == "(" || $0 == ")" }
    }

    private static func seconds(_ stamp: TextPattern.Match) -> TimeInterval {
        let fraction = stamp[3].isEmpty ? 0 : (Double("0." + stamp[3]) ?? 0)
        return (Double(stamp[1]) ?? 0) * 60 + (Double(stamp[2]) ?? 0) + fraction
    }

    private static let lineStamp = TextPattern(#"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordStamp = TextPattern(#"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#)
    private static let offsetTag = TextPattern(#"^\s*\[offset:\s*([+-]?\d+)\s*\]"#, ignoringCase: true)
    private static let spaces = TextPattern(#"\s+"#)
    private static let credits = [
        TextPattern(
            #"^(?:lyrics?|words?|music|song|composition|arrangement|translation|sync(?:ed)?)?\s*(?:written|composed|produced|arranged|provided|licensed|translated|transcribed|synced|synchroni[sz]ed|mixed|mastered)\s+by\b"#,
            ignoringCase: true
        ),
        TextPattern(
            #"^(?:lyricists?|lyrics|composers?|writers?|songwriters?|producers?|arrangers?|arrangement|publishers?|copyright|作词|作詞|作曲|编曲|編曲|词|詞|曲|制作人|製作人|监制|監製|混音|母带|母帶|录音|錄音|和声|和聲|出品|发行|發行)\s*[:：]"#,
            ignoringCase: true
        ),
        TextPattern("^(?:纯音乐|此歌曲为没有填词|没有填词|暂无歌词|無歌詞|インストゥルメンタル)"),
    ]
}
