import Foundation

/// Reads playlists saved as CSV, M3U or plain lines of "Artist - Title".
enum PlaylistFile {
    private static let sizeLimit = 16 * 1_024 * 1_024

    static func read(_ url: URL) throws -> ImportedList {
        // Files from the Files app open only inside such a pair of calls.
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= sizeLimit else { throw LastWaveError.invalidInput("This file is too big to be a playlist.") }
        let name = url.deletingPathExtension().lastPathComponent.replacing("_", with: " ")
        return try parse(Data(contentsOf: url), name: name)
    }

    static func parse(_ data: Data, name: String) throws -> ImportedList {
        guard let text = decode(data) else { throw LastWaveError.invalidInput("This file has no readable text in it.") }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let isM3U = lines.contains { $0.hasPrefix("#EXTM3U") || $0.hasPrefix("#EXTINF") }
        var list = isM3U ? m3u(lines, name: name) : ImportedList(title: name, rows: table(text) ?? lines.compactMap(line))
        list.rows.removeAll { $0.title.isEmpty && $0.videoID == nil }
        guard !list.rows.isEmpty else { throw LastWaveError.invalidInput("No songs were found in this file. It should be a CSV or M3U playlist.") }
        return list
    }

    private static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        let text = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        guard !text.contains(0) else { return nil }
        return String(data: text, encoding: .utf8) ?? String(data: text, encoding: .windowsCP1252)
    }

    // MARK: M3U

    private static func m3u(_ lines: [String], name: String) -> ImportedList {
        var list = ImportedList(title: name, rows: [])
        var pending: ImportedRow?
        for text in lines {
            if text.hasPrefix("#PLAYLIST:") {
                let title = text.dropFirst(10).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { list.title = title }
            } else if text.hasPrefix("#EXTINF:") {
                if let pending { list.rows.append(pending) }
                // "#EXTINF:215,Artist - Title"
                let info = text.dropFirst(8)
                let comma = info.firstIndex(of: ",") ?? info.endIndex
                pending = line(String(info[comma...].dropFirst()))
                let seconds = info[..<comma].prefix { $0.isNumber || $0 == "." }
                if let seconds = TimeInterval(seconds), seconds > 0 { pending?.duration = seconds }
            } else if !text.hasPrefix("#") {
                let file = text.split(whereSeparator: { "/\\".contains($0) }).last.map(String.init) ?? text
                var row = pending ?? (PlaylistLink.videoID(in: text) == nil ? line(withoutExtension(file)) : ImportedRow(title: "", artist: ""))
                row?.videoID = PlaylistLink.videoID(in: text)
                if let row { list.rows.append(row) }
                pending = nil
            }
        }
        if let pending { list.rows.append(pending) }
        return list
    }

    private static func withoutExtension(_ file: String) -> String {
        let name = file.removingPercentEncoding ?? file
        guard let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5 else { return name }
        return String(name[..<dot])
    }

    /// "Artist - Title", with or without a number in front.
    private static func line(_ text: String) -> ImportedRow? {
        if let id = PlaylistLink.videoID(in: text) { return ImportedRow(title: "", artist: "", videoID: id) }
        let text = text.replacing(/^\s*(?:\d{1,4}[.)]\s+|\d{1,3}\s+[-–—]\s+)/, with: "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        guard let dash = text.firstRange(of: /\s+[-–—]\s+/) else { return ImportedRow(title: text, artist: "") }
        return ImportedRow(title: String(text[dash.upperBound...]), artist: String(text[..<dash.lowerBound]))
    }

    // MARK: CSV

    private enum Column { case title, artist, album, duration, link }

    /// Nil when the text is not a table.
    private static func table(_ text: String) -> [ImportedRow]? {
        let separators: [Character] = [",", ";", "\t", "|"]
        // The right separator cuts the first rows into the same number of columns, and into the most.
        func quality(_ separator: Character) -> Int {
            let widths = records(text, separator: separator, limit: 8).map(\.count)
            let counts = Dictionary(grouping: widths.filter { $0 > 1 }, by: \.self).mapValues(\.count)
            guard let usual = counts.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) else { return 0 }
            return usual.value * 1_000 + usual.key
        }
        let rated = separators.map { ($0, quality($0)) }
        guard let best = rated.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        let rows = records(text, separator: best.0)
        guard let first = rows.first else { return nil }

        var columns: [Column: Int] = [:]
        for (index, name) in first.enumerated() {
            if let kind = column(named: name), columns[kind] == nil { columns[kind] = index }
        }
        // Better names win over vaguer ones, whatever their order: "Track Name" over "Name".
        if let title = bestTitle(in: first) { columns[.title] = title }
        let hasHeader = columns[.title] != nil || columns[.link] != nil && columns.count > 1
        if !hasHeader {
            // One column of "Artist - Title" with commas in it is a list of lines, not a table.
            guard rows.allSatisfy({ $0.count == first.count }) else { return nil }
            columns = [.title: 0, .artist: 1, .album: 2]
        }
        return rows.dropFirst(hasHeader ? 1 : 0).map { cells in
            func cell(_ column: Column) -> String {
                guard let index = columns[column], cells.indices.contains(index) else { return "" }
                return cells[index]
            }
            let album = cell(.album)
            return ImportedRow(
                title: cell(.title), artist: cell(.artist), album: album.isEmpty ? nil : album,
                duration: seconds(cell(.duration)), videoID: PlaylistLink.videoID(in: cell(.link))
            )
        }
    }

    private static func plain(_ name: String) -> String {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static let titleNames = [
        "track name", "song name", "track title", "song title", "video title", "title", "titre", "titulo", "titel", "name", "track", "song",
    ]

    private static func bestTitle(in header: [String]) -> Int? {
        let names = header.map(plain)
        return titleNames.lazy.compactMap { names.firstIndex(of: $0) }.first
    }

    private static func column(named name: String) -> Column? {
        switch plain(name) {
        case "artist name s", "artist names", "artist name", "artist s", "artist", "artists", "track artist", "channel title", "channel name", "channel",
             "singer", "artiste", "artista": .artist
        case "album name", "album title", "album": .album
        case "duration ms", "track duration ms", "duration", "track duration", "length", "time": .duration
        case "url", "link", "video id", "videoid", "video url", "track url", "youtube url", "youtube link", "id", "uri": .link
        default: nil
        }
    }

    /// "3:35", "215" or, as Spotify's exports have it, "215000" milliseconds.
    private static func seconds(_ text: String) -> TimeInterval? {
        if let time = MusicParser.duration(text) { return time }
        guard let number = TimeInterval(text), number > 0 else { return nil }
        return number >= 10_000 ? number / 1_000 : number
    }

    private static func records(_ text: String, separator: Character, limit: Int = .max) -> [[String]] {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var isQuoted = false
        var letters = text.makeIterator()
        var pending = letters.next()
        func endField() {
            record.append(field.trimmingCharacters(in: .whitespaces))
            field = ""
        }
        func endRecord() {
            endField()
            if record.contains(where: { !$0.isEmpty }) { records.append(record) }
            record = []
        }
        while let letter = pending, records.count < limit {
            pending = letters.next()
            if letter == "\"" {
                if isQuoted, pending == "\"" {
                    field.append("\"")
                    pending = letters.next()
                } else if isQuoted || field.allSatisfy(\.isWhitespace) {
                    isQuoted.toggle()
                } else {
                    field.append(letter)
                }
            } else if letter == separator, !isQuoted {
                endField()
            } else if letter.isNewline, !isQuoted {
                endRecord()
            } else {
                field.append(letter)
            }
        }
        if records.count < limit, !field.isEmpty || !record.isEmpty { endRecord() }
        return records
    }
}
