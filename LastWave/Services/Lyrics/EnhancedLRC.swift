import Foundation

/// Enhanced LRC: line tags plus `<mm:ss.xx>` word tags when the source
/// timed the words, so other players keep the karaoke sweep.
enum EnhancedLRC {
    static func text(for track: Track, lyrics: Lyrics) -> String {
        var rows = [
            "[ti:\(clean(track.title))]",
            "[ar:\(clean(track.artistLine))]",
        ]
        if let album = track.album?.title, !album.isEmpty { rows.append("[al:\(clean(album))]") }
        if let duration = track.duration, duration > 0 { rows.append("[length:\(stamp(duration))]") }
        rows.append("[re:LastWave]")
        rows.append("[source:\(clean(lyrics.source))]")
        rows.append("")
        for line in lyrics.lines where !line.text.isEmpty {
            guard lyrics.sync != .none, line.end > line.start || line.start > 0 else {
                rows.append(line.text)
                continue
            }
            if line.words.isEmpty {
                rows.append("[\(stamp(line.start))]\(line.text)")
            } else {
                var row = "[\(stamp(line.start))]"
                for (index, word) in line.words.enumerated() {
                    if index > 0, !word.joinsPrevious { row += " " }
                    row += "<\(stamp(word.start))>\(word.text)"
                }
                rows.append(row)
            }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// A shareable `.lrc` in the temporary folder, named for the song.
    static func write(for track: Track, lyrics: Lyrics) -> URL? {
        let name = "\(track.artistLine) - \(track.title)"
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appending(path: "\(name.isEmpty ? "Lyrics" : name).lrc")
        do {
            try Data(text(for: track, lyrics: lyrics).utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func stamp(_ seconds: TimeInterval) -> String {
        let total = max(0, seconds)
        let minutes = Int(total) / 60
        let rest = total - Double(minutes * 60)
        return String(format: "%02d:%05.2f", minutes, rest)
    }

    private static func clean(_ value: String) -> String {
        value.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
