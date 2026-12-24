import Foundation

/// A compiled regular expression. `NSRegularExpression`, because `Regex` is not `Sendable` and has no lookbehind.
struct TextPattern: Sendable {
    struct Match {
        let range: Range<String.Index>
        fileprivate let groups: [String?]
        /// Text of a group, empty when it took no part; 0 is the whole match.
        subscript(group: Int) -> String { groups[group] ?? "" }
    }

    private let regex: NSRegularExpression

    init(_ pattern: String, ignoringCase: Bool = false) {
        // The initialiser can only throw; every pattern is a literal that the tests run.
        regex = try! NSRegularExpression(pattern: pattern, options: ignoringCase ? .caseInsensitive : [])
    }

    func matches(in text: String) -> [Match] {
        regex.matches(in: text, range: Self.whole(text)).compactMap { Self.match($0, in: text) }
    }

    func firstMatch(in text: String) -> Match? {
        regex.firstMatch(in: text, range: Self.whole(text)).flatMap { Self.match($0, in: text) }
    }

    func isFound(in text: String) -> Bool {
        regex.firstMatch(in: text, range: Self.whole(text)) != nil
    }

    /// `template` may use `$1` for the first group.
    func replacing(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: Self.whole(text), withTemplate: template)
    }

    func split(_ text: String) -> [String] {
        var pieces: [String] = []
        var start = text.startIndex
        for match in matches(in: text) {
            pieces.append(String(text[start..<match.range.lowerBound]))
            start = match.range.upperBound
        }
        return pieces + [String(text[start...])]
    }

    private static func whole(_ text: String) -> NSRange { NSRange(text.startIndex..., in: text) }

    private static func match(_ result: NSTextCheckingResult, in text: String) -> Match? {
        guard let range = Range(result.range, in: text) else { return nil }
        let groups = (0..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) }
        }
        return Match(range: range, groups: groups)
    }
}
