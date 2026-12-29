import CryptoKit
import Foundation

/// Lyrics by the listener's provider settings (Auto or a custom order),
/// or from the source chosen for a song. Kept on disk.
actor LyricsRepository: LyricsProviding {
    private struct Saved: Codable {
        /// Nil when no provider had any.
        var lyrics: Lyrics?
        var expiresAt: Date
        /// Provider settings these were found under; a hand-picked source
        /// ignores it, automatic ones are looked up again when it changes.
        var preferenceKey: String?
    }

    private struct LookupFailure: Error, Sendable {
        var message: String
        var httpStatus: Int?

        init(_ error: any Error) {
            message = error.localizedDescription
            if case LastWaveError.http(let status) = error { httpStatus = status } else { httpStatus = nil }
        }

        var thrown: any Error {
            httpStatus.map { LastWaveError.http(status: $0) } ?? LastWaveError.badResponse(message)
        }
    }

    private let fetch: ServiceFetch
    private let tube: InnerTube
    private let folder: URL
    private let sizeLimit: Int
    private let preferences: @Sendable () -> LyricsPreferences
    private let requests = SharedRequests<Lyrics?>(lifetime: .seconds(300))
    /// Translations and romanizations.
    private let readings = SharedRequests<[LyricLine.ID: String]>(lifetime: .seconds(3_600))
    /// Bytes on disk; nil until first counted.
    private var size: Int?

    init(
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 8, totalTimeout: 10),
        tube: InnerTube = .shared,
        folder: URL = .cachesDirectory.appending(path: "Lyrics"),
        sizeLimit: Int = 20_000_000,
        preferences: @escaping @Sendable () -> LyricsPreferences = { .auto }
    ) {
        self.fetch = fetch
        self.tube = tube
        self.folder = folder
        self.sizeLimit = sizeLimit
        self.preferences = preferences
    }

    func lyrics(for track: Track) async throws -> Lyrics? {
        guard track.podcast == nil else { return nil }
        let saved = load(track)
        let key = preferences().fingerprint
        if let saved, saved.expiresAt > .now,
           saved.lyrics?.isChosen == true || saved.preferenceKey == key {
            return saved.lyrics
        }
        do {
            return try await requests.value(for: "\(key)|\(track.id)") { try await self.look(for: track) }
        } catch {
            // Old lyrics beat none while offline.
            if let lyrics = saved?.lyrics { return lyrics }
            throw error
        }
    }

    func lyrics(for track: Track, from source: LyricsSource) async throws -> Lyrics? {
        guard track.podcast == nil else { return nil }
        let (fetch, tube) = (fetch, tube)
        return try await requests.value(for: "\(source.rawValue)|\(track.id)") {
            try await ServiceHTTP.withDeadline(.seconds(12)) { try await source.find(track, fetch, tube) }
        }
    }

    func choose(_ lyrics: Lyrics?, for track: Track) {
        guard var lyrics else {
            try? FileManager.default.removeItem(at: file(for: track))
            return
        }
        lyrics.isChosen = true
        save(lyrics, for: track, keepingFor: 3_650 * 86_400)
    }

    func translate(_ lines: [LyricLine], to language: String) async throws -> [LyricLine.ID: String] {
        let fetch = fetch
        return try await readings.value(for: Self.key(language, lines)) { try await LyricsTranslator.translate(lines, to: language, fetch) }
    }

    func romanize(_ lines: [LyricLine]) async throws -> [LyricLine.ID: String] {
        let fetch = fetch
        return try await readings.value(for: Self.key("", lines)) { try await LyricsTranslator.romanize(lines, fetch) }
    }

    private static func key(_ language: String, _ lines: [LyricLine]) -> String {
        "\(language)|" + lines.map(\.text).joined(separator: "\n")
    }

    private func look(for track: Track) async throws -> Lyrics? {
        let choice = preferences()
        switch choice.mode {
        case .custom:
            return try await lookInOrder(choice.resolvedOrder, for: track, key: choice.fingerprint)
        case .auto:
            return try await lookAutomatically(choice, for: track)
        }
    }

    /// Custom order is strict: the first enabled provider with lyrics wins,
    /// even when a later one timed the words.
    private func lookInOrder(_ sources: [LyricsSource], for track: Track, key: String) async throws -> Lyrics? {
        var failure: LookupFailure?
        var answered = 0
        for source in sources {
            switch await ask(source, for: track) {
            case .success(let lyrics):
                answered += 1
                if let lyrics {
                    save(lyrics, for: track, keepingFor: (lyrics.sync == .word ? 180 : 7) * 86_400, preferenceKey: key)
                    return lyrics
                }
            case .failure(let error):
                failure = error
            }
        }
        if answered == 0, let failure { throw failure.thrown }
        if failure == nil { save(nil, for: track, keepingFor: 3_600, preferenceKey: key) }
        return nil
    }

    /// Auto: LastWave first (word timing there ends the search), then the
    /// other word-capable providers together, best timing winning with the
    /// auto order breaking ties. YouTube Music is the last resort.
    private func lookAutomatically(_ choice: LyricsPreferences, for track: Track) async throws -> Lyrics? {
        let key = choice.fingerprint
        var failure: LookupFailure?
        var answered = 0
        var best: (priority: Int, lyrics: Lyrics)?

        func consider(_ priority: Int, _ result: Result<Lyrics?, LookupFailure>) {
            switch result {
            case .success(let lyrics):
                answered += 1
                guard let lyrics else { return }
                if let current = best {
                    let better = rank(lyrics) > rank(current.lyrics)
                        || (rank(lyrics) == rank(current.lyrics) && priority < current.priority)
                    if better { best = (priority, lyrics) }
                } else {
                    best = (priority, lyrics)
                }
            case .failure(let error):
                failure = error
            }
        }

        consider(0, await ask(.lastWave, for: track))
        if best?.lyrics.sync != .word {
            let rest = LyricsPreferences.autoOrder.dropFirst().filter { $0 != .youTubeMusic }
            let (fetch, tube) = (fetch, tube)
            await withTaskGroup(of: (Int, Result<Lyrics?, LookupFailure>).self) { group in
                for (offset, source) in rest.enumerated() {
                    group.addTask {
                        do {
                            let lyrics = try await ServiceHTTP.withDeadline(.seconds(12)) {
                                try await source.find(track, fetch, tube)
                            }
                            return (offset + 1, .success(lyrics))
                        } catch {
                            return (offset + 1, .failure(LookupFailure(error)))
                        }
                    }
                }
                for await (priority, result) in group { consider(priority, result) }
            }
        }
        if best == nil, choice.includeYouTubeInAuto {
            consider(LyricsPreferences.autoOrder.count - 1, await ask(.youTubeMusic, for: track))
        }
        if let best {
            let days: Double = best.lyrics.sync == .word ? 180 : 7
            save(best.lyrics, for: track, keepingFor: best.lyrics.sync == .word || failure == nil ? days * 86_400 : 3_600, preferenceKey: key)
            return best.lyrics
        }
        if answered == 0, let failure { throw failure.thrown }
        if failure == nil { save(nil, for: track, keepingFor: 3_600, preferenceKey: key) }
        return nil
    }

    private func rank(_ lyrics: Lyrics) -> Int {
        switch lyrics.sync {
        case .word: 2
        case .line: 1
        case .none: 0
        }
    }

    private func ask(_ source: LyricsSource, for track: Track) async -> Result<Lyrics?, LookupFailure> {
        let (fetch, tube) = (fetch, tube)
        do {
            return .success(try await ServiceHTTP.withDeadline(.seconds(12)) { try await source.find(track, fetch, tube) })
        } catch {
            return .failure(LookupFailure(error))
        }
    }

    // MARK: Disk

    private func file(for track: Track) -> URL {
        let name = SHA256.hash(data: Data(track.id.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: "\(name).json")
    }

    private func load(_ track: Track) -> Saved? {
        (try? Data(contentsOf: file(for: track))).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    private func save(_ lyrics: Lyrics?, for track: Track, keepingFor seconds: TimeInterval, preferenceKey: String? = nil) {
        let saved = Saved(
            lyrics: lyrics, expiresAt: Date(timeIntervalSinceNow: seconds),
            preferenceKey: preferenceKey ?? preferences().fingerprint
        )
        guard let data = try? JSONEncoder().encode(saved) else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file(for: track), options: .atomic)
        } catch {
            return
        }
        let total = size.map { $0 + data.count } ?? files().reduce(0) { $0 + $1.size }
        size = total
        if total > sizeLimit { prune() }
    }

    /// Deletes the oldest files until a fifth of the space is free.
    private func prune() {
        var left = files().sorted { $0.date > $1.date }
        var total = left.reduce(0) { $0 + $1.size }
        while total > sizeLimit * 4 / 5, let oldest = left.popLast() {
            try? FileManager.default.removeItem(at: oldest.url)
            total -= oldest.size
        }
        size = total
    }

    private func files() -> [(url: URL, size: Int, date: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        return (urls ?? []).compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
    }
}

/// `GET /v1/lyrics` on clashgram.org.
enum LastWaveLyrics {
    private struct Answer: Decodable {
        struct Line: Decodable {
            var start: Double
            var end: Double?
            var text: String
            var isBg: Bool?
            var vocalist: String?
            var romanized: String?
            var words: [Word]?

            var isBackground: Bool { isBg ?? false }
        }

        struct Word: Decodable {
            var text: String
            var start: Double
            var end: Double?
        }

        var durationMs: Double?
        var lines: [Line]
    }

    @Sendable static func find(_ track: Track, _ fetch: ServiceFetch) async throws -> Lyrics? {
        let song = SongIdentity(track)
        var query = ["title": song.title, "artist": song.artist, "album": song.album, "isrc": track.isrc ?? "", "yt_id": track.id]
        if song.duration > 0 { query["duration"] = String(song.duration) }
        guard let data = try await LyricsRequest.data(from: "https://clashgram.org/v1/lyrics", query, fetch) else { return nil }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> Lyrics? {
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        let entries = answer.lines.filter { !$0.text.allSatisfy(\.isWhitespace) }.sorted { $0.start < $1.start }
        var lines: [LyricLine] = []
        for (index, entry) in entries.enumerated() {
            // Backing vocals may overlap the lead, two rows of the same kind may not.
            let next = entries.dropFirst(index + 1).first { $0.start > entry.start && $0.isBackground == entry.isBackground }?.start
            let lineEnd: Double = entry.end ?? next ?? answer.durationMs ?? (entry.start + 5_000)
            let end = max(entry.start, min(lineEnd, next ?? .infinity))
            lines.append(LyricLine(
                id: index,
                text: entry.text.trimmingCharacters(in: .whitespacesAndNewlines),
                start: entry.start / 1_000,
                end: end / 1_000,
                words: words(of: entry, lineEnd: end),
                romanized: entry.romanized.flatMap { $0.isEmpty ? nil : $0 },
                role: entry.isBackground ? .background : entry.vocalist == "v2" ? .duet : .lead
            ))
        }
        guard !lines.isEmpty else { return nil }
        return Lyrics(lines: lines, sync: lines.contains { !$0.words.isEmpty } ? .word : .line, source: LyricsSource.lastWave.title)
    }

    /// Joins follow the line's own text, since spaces between timed pieces are not always sent. Missing ends
    /// run to the next word.
    private static func words(of line: Answer.Line, lineEnd: Double) -> [LyricWord] {
        let pieces = line.words ?? []
        var words: [LyricWord] = []
        var cursor = line.text.startIndex
        var hadSpace = true
        for (index, piece) in pieces.enumerated() {
            let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || piece.text.first?.isWhitespace == true { hadSpace = true }
            if text.isEmpty { continue }
            var isSeparated = hadSpace
            if let found = line.text.range(of: text, range: cursor..<line.text.endIndex) {
                isSeparated = line.text[cursor..<found.lowerBound].contains(where: \.isWhitespace)
                cursor = found.upperBound
            }
            let next = pieces.dropFirst(index + 1).first { !$0.text.allSatisfy(\.isWhitespace) }?.start
            let end = min(piece.end ?? next ?? lineEnd, next ?? .infinity)
            words.append(LyricWord(
                text: text,
                start: piece.start / 1_000,
                end: max(piece.start, end) / 1_000,
                joinsPrevious: !words.isEmpty && !isSeparated
            ))
            hadSpace = piece.text.last?.isWhitespace == true
        }
        return words
    }
}

enum LRCLIBLyrics {
    struct Record: Decodable {
        var trackName: String?
        var artistName: String?
        var albumName: String?
        var duration: Double?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    @Sendable static func find(_ track: Track, _ fetch: ServiceFetch) async throws -> Lyrics? {
        let song = SongIdentity(track)
        guard !song.title.isEmpty, !song.artist.isEmpty else { return nil }
        if !song.album.isEmpty, song.duration > 0 {
            let exact = [
                "track_name": song.title, "artist_name": track.primaryArtist, "album_name": song.album, "duration": String(song.duration),
            ]
            if let data = try await LyricsRequest.data(from: "https://lrclib.net/api/get", exact, fetch),
               let lyrics = read(try JSONDecoder().decode(Record.self, from: data)), lyrics.sync != .none {
                return lyrics
            }
        }
        for query in SongMatcher.queries(for: song).prefix(2) {
            guard let data = try await LyricsRequest.data(from: "https://lrclib.net/api/search", ["q": query], fetch) else { continue }
            if let lyrics = best(of: try JSONDecoder().decode([Record].self, from: data), for: song) { return lyrics }
        }
        return nil
    }

    /// The same recording rules as for audio; then synced before plain, and close in length before far.
    static func best(of records: [Record], for song: SongIdentity) -> Lyrics? {
        typealias Match = (lyrics: Lyrics, offBy: Double, score: Int)
        let matching: [Match] = records.compactMap { record in
            let found = SongIdentity(
                title: record.trackName ?? "", artist: record.artistName ?? "", album: record.albumName ?? "", duration: record.duration ?? 0
            )
            guard let score = SongMatcher.score(found, for: song), let lyrics = read(record) else { return nil }
            let offBy = song.duration > 0 && found.duration > 0 ? abs(Double(song.duration - found.duration)) : 0
            return (lyrics, offBy, score)
        }
        let ranked = matching.sorted { $0.score > $1.score }
        for isSynced in [true, false] {
            for limit in [8, 30, Double.infinity] {
                if let match = ranked.first(where: { ($0.lyrics.sync != .none) == isSynced && $0.offBy <= limit }) { return match.lyrics }
            }
        }
        return nil
    }

    static func read(_ record: Record) -> Lyrics? {
        let synced = LRCParser.lines(from: record.syncedLyrics ?? "")
        return Lyrics(synced.isEmpty ? LyricLine.plain(record.plainLyrics ?? "") : synced, from: .lrclib)
    }
}

enum LyricsRequest {
    /// Nil when the server does not know the song.
    static func data(from address: String, _ query: [String: String], _ fetch: ServiceFetch) async throws -> Data? {
        guard var parts = URLComponents(string: address) else { return nil }
        if !query.isEmpty {
            parts.queryItems = query.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        // Servers read a bare "+" as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { return nil }
        return try await send(URLRequest(url: url), fetch)
    }

    static func post(to address: String, _ form: [String: String], _ fetch: ServiceFetch) async throws -> Data {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&").utf8)
        guard let data = try await send(request, fetch) else { throw LastWaveError.http(status: 404) }
        return data
    }

    private static func send(_ request: URLRequest, _ fetch: ServiceFetch) async throws -> Data? {
        var request = request
        request.setValue("LastWave-iOS (https://github.com/Clash-Projects/LastWave-iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await fetch(request)
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200 else { throw LastWaveError.http(status: response.statusCode) }
        return data
    }
}
