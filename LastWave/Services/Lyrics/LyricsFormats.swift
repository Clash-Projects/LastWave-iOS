import Foundation

extension Lyrics {
    /// Nil without lines.
    init?(_ lines: [LyricLine], from source: LyricsSource) {
        guard !lines.isEmpty else { return nil }
        let sync: Sync = lines.contains { !$0.words.isEmpty } ? .word : lines.contains { $0.end > $0.start } ? .line : .none
        self.init(lines: lines, sync: sync, source: source.title)
    }
}

/// A word or syllable as services send it, together with the spaces around it.
struct LyricPiece {
    var text: String
    var start: TimeInterval
    var end: TimeInterval
}

extension LyricLine {
    /// Nil when nothing is sung. `numbered` gives the line its place.
    init?(pieces: [LyricPiece], start: TimeInterval? = nil, end: TimeInterval? = nil, role: Role = .lead) {
        var words: [LyricWord] = []
        var isSeparated = true
        for piece in pieces {
            let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if piece.text.first?.isWhitespace == true { isSeparated = true }
            if text.isEmpty { continue }
            words.append(LyricWord(
                text: text, start: piece.start, end: max(piece.start, piece.end), joinsPrevious: !words.isEmpty && !isSeparated
            ))
            isSeparated = piece.text.last?.isWhitespace == true
        }
        if role == .background { words = LRCParser.withoutParentheses(words) }
        guard let first = words.first, let last = words.last else { return nil }
        let text = words.reduce("") { $0 + ($0.isEmpty || $1.joinsPrevious ? "" : " ") + $1.text }
        self.init(id: 0, text: text, start: start ?? first.start, end: end ?? last.end, words: words, role: role)
    }

    /// Lines without any times, as in a booklet.
    static func plain(_ text: String) -> [LyricLine] {
        numbered(text.split(whereSeparator: \.isNewline).map {
            LyricLine(id: 0, text: $0.trimmingCharacters(in: .whitespaces), start: 0, end: 0)
        })
    }

    /// In the order they are sung, without credits. A line without an end runs to the next one.
    static func numbered(_ lines: [LyricLine]) -> [LyricLine] {
        let isTimed = lines.contains { $0.start > 0 }
        var sorted = lines.filter { !$0.text.isEmpty && !LRCParser.isCredit($0.text) }.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        for index in sorted.indices {
            sorted[index].id = index
            if isTimed, sorted[index].end <= sorted[index].start {
                sorted[index].end = sorted[(index + 1)...].first { $0.start > sorted[index].start }?.start ?? sorted[index].start + 5
            }
        }
        return sorted
    }
}

/// The TTML that Apple Music made common: a `p` per line, a timed `span` per word, and more spans around backing vocals.
final class TTMLParser: NSObject, XMLParserDelegate {
    private struct Span {
        var start: TimeInterval?
        var end: TimeInterval?
        /// Has a time of its own, unlike a whole line or a wrapper.
        var isWord = false
        var isBacking = false
        var isSkipped = false
    }

    private struct Row {
        var pieces: [LyricPiece] = []
        /// Some of the text has no time of its own.
        var isLoose = false

        func line(start: TimeInterval?, end: TimeInterval?, role: LyricLine.Role) -> LyricLine? {
            var line = LyricLine(pieces: pieces, start: start, end: end, role: role)
            if isLoose { line?.words = [] }
            return line
        }
    }

    private var lines: [LyricLine] = []
    private var firstSinger: String?
    private var groups: Set<String> = ["v1000"]
    /// The open `p` and the spans in it.
    private var spans: [Span] = []
    private var singer: String?
    private var lead = Row()
    private var backing = Row()
    private var text = ""

    static func lines(from text: String) -> [LyricLine] {
        let reader = TTMLParser()
        let parser = XMLParser(data: Data(text.utf8))
        parser.delegate = reader
        parser.parse()
        return LyricLine.numbered(reader.lines)
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]
    ) {
        takeText()
        let start = attributes["begin"].flatMap(Self.seconds)
        let end = attributes["end"].flatMap(Self.seconds)
        switch name.split(separator: ":").last {
        case "agent":
            guard let id = attributes["xml:id"] else { return }
            if attributes["type"] == "group" { groups.insert(id) } else { firstSinger = firstSinger ?? id }
        case "p":
            spans = [Span(start: start, end: end)]
            singer = attributes["ttm:agent"]
            (lead, backing) = (Row(), Row())
        case "span":
            guard let around = spans.last else { return }
            let role = attributes["ttm:role"]
            spans.append(Span(
                start: start ?? around.start, end: end ?? around.end, isWord: role == nil && start != nil,
                isBacking: around.isBacking || role == "x-bg",
                isSkipped: around.isSkipped || role == "x-translation" || role == "x-roman"
            ))
        case "br": text = " "
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !spans.isEmpty { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        takeText()
        switch name.split(separator: ":").last {
        case "span": if spans.count > 1 { spans.removeLast() }
        case "p":
            let isSecond = singer.map { !groups.contains($0) && $0 != firstSinger ?? "v1" } ?? false
            lines += [
                lead.line(start: spans.first?.start, end: spans.first?.end, role: isSecond ? .duet : .lead),
                backing.line(start: nil, end: nil, role: .background),
            ].compactMap(\.self)
            spans = []
        default: break
        }
    }

    private func takeText() {
        defer { text = "" }
        guard let span = spans.last, !span.isSkipped, !text.isEmpty else { return }
        let isLoose = !span.isWord && !text.allSatisfy(\.isWhitespace)
        let piece = LyricPiece(text: text, start: span.start ?? 0, end: span.end ?? 0)
        if span.isBacking {
            backing.pieces.append(piece)
            backing.isLoose = backing.isLoose || isLoose
        } else {
            lead.pieces.append(piece)
            lead.isLoose = lead.isLoose || isLoose
        }
    }

    /// `1:02:03.4`, `2:03.4`, `123.4` or `123.4s`.
    private static func seconds(_ stamp: String) -> TimeInterval? {
        let parts = stamp.split(separator: ":").map { Double($0.hasSuffix("s") ? $0.dropLast() : $0) }
        return parts.isEmpty || parts.contains(nil) ? nil : parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }
}

/// Karaoke files of the Chinese services: a row is `[start,length]` in milliseconds and then its words with their times.
enum KaraokeFormat {
    /// Kugou: `<after the row's start,length,0>word`
    case krc
    /// NetEase: `(start,length,0)word`
    case yrc
    /// QQ: `word(start,length)`
    case qrc

    private static let row = TextPattern(#"^\[(\d+),(\d+)\](.*)$"#)
    private static let krcWord = TextPattern(#"<(\d+),(\d+),-?\d+>(.*?)(?=<\d+,\d+,-?\d+>|$)"#)
    private static let yrcWord = TextPattern(#"\((\d+),(\d+),-?\d+\)(.*?)(?=\(\d+,\d+,-?\d+\)|$)"#)
    private static let qrcWord = TextPattern(#"(.*?)\((\d+),(\d+)\)"#)

    func lines(from text: String) -> [LyricLine] {
        var rows = text.split(whereSeparator: \.isNewline).compactMap { line(String($0)) }
        // Before the singing come the song's name and the people behind it.
        if let first = rows.first, first.start < 1, first.text.contains(" - ") { rows.removeFirst() }
        rows.removeFirst(rows.prefix { $0.text.contains("：") || $0.text.contains(" : ") }.count)
        return LyricLine.numbered(rows)
    }

    private func line(_ row: String) -> LyricLine? {
        guard let row = Self.row.firstMatch(in: row) else { return nil }
        func seconds(_ text: String) -> TimeInterval { (Double(text) ?? 0) / 1_000 }
        let start = seconds(row[1])
        let pattern = switch self {
        case .krc: Self.krcWord
        case .yrc: Self.yrcWord
        case .qrc: Self.qrcWord
        }
        let pieces = pattern.matches(in: row[3]).map { word in
            let from = self == .qrc ? seconds(word[2]) : seconds(word[1]) + (self == .krc ? start : 0)
            return LyricPiece(text: self == .qrc ? word[1] : word[3], start: from, end: from + seconds(self == .qrc ? word[3] : word[2]))
        }
        return LyricLine(pieces: pieces, start: start, end: start + seconds(row[2]))
    }

    /// Kugou scrambles its files with a fixed key and packs them.
    static func unpackKRC(_ data: Data) -> String? {
        let key: [UInt8] = [0x40, 0x47, 0x61, 0x77, 0x5E, 0x32, 0x74, 0x47, 0x51, 0x36, 0x31, 0x2D, 0xCE, 0xD2, 0x6E, 0x69]
        guard data.starts(with: Data("krc1".utf8)) else { return nil }
        let packed = Data(data.dropFirst(4).enumerated().map { $0.element ^ key[$0.offset % key.count] })
        // Foundation wants the bare stream, without zlib's header.
        guard let text = try? (Data(packed.dropFirst(2)) as NSData).decompressed(using: .zlib) else { return nil }
        return String(decoding: text as Data, as: UTF8.self)
    }
}
