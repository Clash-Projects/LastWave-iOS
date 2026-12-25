import Foundation

/// Reads lyrics in another language or in Latin letters. Google gets the text and nothing about the song or the listener.
enum LyricsTranslator {
    /// Google's names for the two answers.
    private enum Answer: String {
        case translation = "t", romanization = "rm"
        /// Where each part of the answer has it.
        var column: Int { self == .translation ? 0 : 3 }
    }

    /// Often written in Latin letters, which Google recognises but translates badly.
    private static let ownScripts: Set = ["hi", "bn", "ta", "te", "kn", "ml", "mr", "gu", "pa", "ur", "ne"]
    /// Google takes about 5,000 characters.
    private static let batchSize = 3_500

    /// Only lines that read differently in `target`. Throws `notFound` when the song is in that language.
    static func translate(_ lines: [LyricLine], to target: String, _ fetch: ServiceFetch) async throws -> [LyricLine.ID: String] {
        let texts = MusicParser.uniqueValues(lines.map(\.text).filter { !$0.isEmpty })
        guard !texts.isEmpty else { return [:] }
        let first = try await ask(.translation, texts, to: target, fetch)
        let language = first.language
        var answers = first.texts
        if language == target { throw LastWaveError.notFound("These lyrics are already in this language.") }
        if let language, ownScripts.contains(language), texts.count(where: isForeign) * 2 < texts.count,
           // "From English" makes Google spell the words in their own script.
           let spelled = try? await ask(.translation, texts, from: "en", to: language, fetch).texts,
           let better = try? await ask(.translation, MusicParser.uniqueValues(Array(spelled.values)), from: language, to: target, fetch).texts {
            for (text, own) in spelled { answers[text] = better[own] ?? answers[text] }
        }
        return byLine(lines, answers)
    }

    /// Lines in other scripts, as they sound. Leaves out those that came with a romanization.
    static func romanize(_ lines: [LyricLine], _ fetch: ServiceFetch) async throws -> [LyricLine.ID: String] {
        let wanted = lines.filter { ($0.romanized ?? "").isEmpty && isForeign($0.text) }
        guard !wanted.isEmpty else { return [:] }
        return byLine(wanted, try await ask(.romanization, MusicParser.uniqueValues(wanted.map(\.text)), to: "en", fetch).texts)
    }

    /// Has letters that aren't Latin.
    static func isForeign(_ text: String) -> Bool {
        text.unicodeScalars.contains { letter in
            guard letter.properties.isAlphabetic else { return false }
            return switch letter.value {
            case ..<0x0370, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xFB00...0xFB06, 0xFF21...0xFF5A: false
            default: true
            }
        }
    }

    private static func byLine(_ lines: [LyricLine], _ answers: [String: String]) -> [LyricLine.ID: String] {
        func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return lines.reduce(into: [:]) { result, line in
            if let answer = answers[line.text], letters(answer) != letters(line.text) { result[line.id] = answer }
        }
    }

    // MARK: Google

    private static let mark = TextPattern(#"\s*\[\s*#\s*\p{Nd}+\s*#\s*\]\s*"#)

    private static func ask(
        _ kind: Answer, _ texts: [String], from source: String = "auto", to target: String, _ fetch: ServiceFetch
    ) async throws -> (texts: [String: String], language: String?) {
        var waiting: [[String]] = [[]]
        var length = 0
        for text in texts {
            length += text.count + 12
            if length > batchSize, waiting.last?.isEmpty == false {
                waiting.append([])
                length = text.count + 12
            }
            waiting[waiting.count - 1].append(text)
        }
        var found: [String: String] = [:]
        var language: String?
        var splits = 0
        while !waiting.isEmpty {
            let batch = waiting.removeFirst()
            // Numbered marks between the lines survive the translation and tell its lines apart.
            let text = batch.enumerated().map { $0.offset == 0 ? $0.element : String(format: "\n[#%04d#]\n", $0.offset) + $0.element }.joined()
            let answer = JSONNode(try await LyricsRequest.post(
                to: "https://translate.googleapis.com/translate_a/single",
                ["client": "dict-chrome-ex", "sl": source, "tl": target, "dt": kind.rawValue, "q": text], fetch
            )).array
            guard let parts = answer.first?.array else { throw LastWaveError.badResponse("Google sent an unreadable answer.") }
            language = language ?? answer.dropFirst(2).first?.string
            let lines = mark.split(parts.compactMap { $0.array.dropFirst(kind.column).first?.string }.joined())
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if lines.count == batch.count {
                for (text, line) in zip(batch, lines) where !line.isEmpty { found[text] = line }
            } else if batch.count > 1, splits < 6 {
                // A mark got lost. In halves, most lines still arrive.
                splits += 1
                let half = batch.count / 2
                waiting.insert(contentsOf: [Array(batch[..<half]), Array(batch[half...])], at: 0)
            }
        }
        return (found, language)
    }
}
