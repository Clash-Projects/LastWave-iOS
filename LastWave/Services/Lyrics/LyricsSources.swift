import Foundation

extension LyricsSource {
    /// Asks this service alone. Nil when it doesn't have the song.
    func find(_ track: Track, _ fetch: ServiceFetch, _ tube: InnerTube) async throws -> Lyrics? {
        let song = SongIdentity(track)
        if self != .lastWave, song.title.isEmpty || song.artist.isEmpty { return nil }
        let artist = track.primaryArtist
        let length = song.duration > 0 ? String(song.duration) : ""
        let lines: [LyricLine]
        switch self {
        case .lastWave: return try await LastWaveLyrics.find(track, fetch)
        case .lrclib: return try await LRCLIBLyrics.find(track, fetch)
        case .appleMusic: lines = try await Self.appleMusicLines(song, fetch)
        case .syllableSync:
            let hits = try await Self.json("https://lyrics-api.binimum.org/", ["track": song.title, "artist": artist, "duration": length], fetch)
            let best = Self.sameRecording(hits["results"].array, song) {
                SongIdentity(title: $0["track_name"].string ?? "", artist: $0["artist_name"].string ?? "", duration: $0["duration"].double ?? 0)
            }
            guard let file = best?["lyricsUrl"].string, file.hasPrefix("https://") else { return nil }
            lines = TTMLParser.lines(from: try await LyricsRequest.data(from: file, [:], fetch).map { String(decoding: $0, as: UTF8.self) } ?? "")
        case .betterLyrics, .qqMusic:
            let path = self == .qqMusic ? "qq/getLyrics" : "getLyrics"
            let query = ["s": song.title, "a": artist, "d": length, "al": song.album]
            do {
                let answer = try await Self.json("https://lyrics-api.boidu.dev/\(path)", query, fetch)
                lines = self == .qqMusic ? Self.qqLines(answer["lyrics"].string ?? "") : TTMLParser.lines(from: answer["ttml"].string ?? "")
            } catch LastWaveError.http(status: 401) {
                // Only songs that somebody with a key has asked for are free.
                return nil
            }
        case .kugou: lines = try await Self.kugouLines(song, artist: artist, fetch)
        case .netEase: lines = try await Self.netEaseLines(song, fetch)
        case .lyricsPlus:
            let query = ["title": song.title, "artist": artist, "duration": length, "album": song.album, "source": "apple,lyricsplus,spotify"]
            lines = Self.lyricsPlusLines(try await Self.json("https://lyricsplus.binimum.org/v2/lyrics/get", query, fetch))
        case .unison:
            let answer = try await Self.json("https://unison.boidu.dev/lyrics", ["song": song.title, "artist": artist, "duration": length], fetch)["data"]
            let text = answer["lyrics"].string ?? ""
            lines = switch answer["format"].string {
            case "ttml": TTMLParser.lines(from: text)
            case "lrc": LRCParser.lines(from: text)
            default: LyricLine.plain(text)
            }
        case .simpMusic: lines = try await Self.simpMusicLines(track.id, fetch)
        case .lyricsOvh:
            let path = [artist, song.title].map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }.joined(separator: "/")
            let answer = try await Self.json("https://api.lyrics.ovh/v1/\(path)", [:], fetch)
            lines = LyricLine.plain(answer["lyrics"].string ?? "")
        case .youTubeMusic: lines = try await Self.youTubeMusicLines(track.id, tube)
        }
        return Lyrics(lines, from: self)
    }

    /// SimpMusic's crowd database, keyed by the YouTube video ID itself,
    /// so no title matching is needed. Rich sync when it has it.
    private static func simpMusicLines(_ id: Track.ID, _ fetch: ServiceFetch) async throws -> [LyricLine] {
        let answer = try await json("https://api-lyrics.simpmusic.org/v1/\(id)", [:], fetch)
        let record = answer["data"].array.first ?? answer["data"]
        for key in ["richSyncLyrics", "syncedLyrics"] {
            let text = record[key].string ?? ""
            if text.isEmpty { continue }
            let timed = LRCParser.lines(from: text)
            if !timed.isEmpty { return timed }
            let rich = richSyncLines(text)
            if !rich.isEmpty { return rich }
        }
        return LyricLine.plain(record["plainLyric"].string ?? record["plainLyrics"].string ?? "")
    }

    /// Rich sync as a JSON list of lines with word times, when it is not LRC.
    static func richSyncLines(_ text: String) -> [LyricLine] {
        let rows = JSONNode(Data(text.utf8)).array
        let lines: [LyricLine] = rows.compactMap { row in
            let words: [LyricWord] = row["words"].array.compactMap { word in
                guard let piece = word["text"].string, !piece.isEmpty else { return nil }
                let start = (word["startTimeMs"].double ?? word["start"].double ?? 0) / 1_000
                let end = (word["endTimeMs"].double ?? word["end"].double ?? 0) / 1_000
                return LyricWord(text: piece, start: start, end: max(start, end))
            }
            let body = row["text"].string ?? words.map(\.text).joined(separator: " ")
            guard !body.isEmpty else { return nil }
            let start = (row["startTimeMs"].double ?? row["start"].double ?? (words.first?.start ?? 0) * 1_000) / 1_000
            let end = (row["endTimeMs"].double ?? row["end"].double ?? (words.last?.end ?? start + 5) * 1_000) / 1_000
            return LyricLine(id: 0, text: body, start: start, end: max(start, end), words: words)
        }
        return LyricLine.numbered(lines.sorted { $0.start < $1.start })
    }

    // MARK: Apple Music, Kugou, NetEase, YouTube Music

    private static func appleMusicLines(_ song: SongIdentity, _ fetch: ServiceFetch) async throws -> [LyricLine] {
        let query = ["term": SongMatcher.queries(for: song).first ?? song.title, "entity": "song", "limit": "10"]
        let hits = try await json("https://itunes.apple.com/search", query, fetch)["results"].array
        let best = sameRecording(hits, song) {
            SongIdentity(
                title: $0["trackName"].string ?? "", artist: $0["artistName"].string ?? "", album: $0["collectionName"].string ?? "",
                duration: ($0["trackTimeMillis"].double ?? 0) / 1_000
            )
        }
        guard let id = best?["trackId"].string else { return [] }
        let answer = try await json("https://lyrics.paxsenix.org/apple-music/lyrics", ["id": id, "ttml": "true"], fetch)
        return TTMLParser.lines(from: answer["content"].string ?? "")
    }

    private static func kugouLines(_ song: SongIdentity, artist: String, _ fetch: ServiceFetch) async throws -> [LyricLine] {
        let client = ["ver": "1", "client": "pc"]
        let query = ["man": "yes", "keyword": "\(artist) - \(song.title)", "duration": song.duration > 0 ? "\(song.duration * 1_000)" : ""]
        let hits = try await json("https://lyrics.kugou.com/search", query.merging(client) { $1 }, fetch)["candidates"].array
        let best = sameRecording(hits, song) {
            SongIdentity(title: $0["song"].string ?? "", artist: $0["singer"].string ?? "", duration: ($0["duration"].double ?? 0) / 1_000)
        }
        guard let id = best?["id"].string, let key = best?["accesskey"].string else { return [] }
        let file = try await json(
            "https://lyrics.kugou.com/download", ["id": id, "accesskey": key, "fmt": "krc", "charset": "utf8"].merging(client) { $1 }, fetch
        )
        let text = file["content"].string.flatMap { Data(base64Encoded: $0) }.flatMap(KaraokeFormat.unpackKRC)
        return KaraokeFormat.krc.lines(from: text ?? "")
    }

    private static func netEaseLines(_ song: SongIdentity, _ fetch: ServiceFetch) async throws -> [LyricLine] {
        let query = ["s": SongMatcher.queries(for: song).first ?? song.title, "type": "1", "limit": "10"]
        let hits = try await json("https://music.163.com/api/search/get", query, fetch)["result", "songs"].array
        let best = sameRecording(hits, song) { hit in
            SongIdentity(
                title: hit["name"].string ?? "", artist: hit["artists"].array.compactMap { $0["name"].string }.joined(separator: ", "),
                album: hit["album", "name"].string ?? "", duration: (hit["duration"].double ?? 0) / 1_000
            )
        }
        guard let id = best?["id"].string else { return [] }
        let answer = try await json("https://music.163.com/api/song/lyric", ["id": id, "lv": "1", "yv": "1"], fetch)
        let words = KaraokeFormat.yrc.lines(from: answer["yrc", "lyric"].string ?? "")
        return words.isEmpty ? LRCParser.lines(from: answer["lrc", "lyric"].string ?? "") : words
    }

    /// The lyrics tab of YouTube Music. Only the phone apps get times with it.
    private static func youTubeMusicLines(_ id: Track.ID, _ tube: InnerTube) async throws -> [LyricLine] {
        let page = JSONNode(try await tube.post("next", ["videoId": id, "isAudioOnly": true]))
        guard let tab = page.all("browseId").compactMap(\.string).first(where: { $0.hasPrefix("MPLY") }) else { return [] }
        let app = InnerTube.Client(
            id: "ANDROID_MUSIC", name: "ANDROID_MUSIC", number: "21", version: "7.27.52", key: "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30",
            userAgent: "com.google.android.apps.youtube.music/7.27.52 (Linux; U; Android 11) gzip",
            device: ["osName": "Android", "osVersion": "11", "androidSdkVersion": "30"]
        )
        let answer = JSONNode(try await tube.post("browse", ["browseId": tab], as: app))
        let rows = answer.all("timedLyricsData").first { !$0.array.isEmpty }?.array ?? []
        return LyricLine.numbered(rows.compactMap { row in
            let text = (row["lyricLine"].string ?? "").trimmingCharacters(in: .whitespaces)
            guard text != "♪" else { return nil }
            func time(_ name: String) -> TimeInterval { (row["cueRange", name].double ?? 0) / 1_000 }
            return LyricLine(id: 0, text: text, start: time("startTimeMilliseconds"), end: time("endTimeMilliseconds"))
        })
    }

    // MARK: Reading answers

    static func qqLines(_ file: String) -> [LyricLine] {
        KaraokeFormat.qrc.lines(from: qqContent.firstMatch(in: file)?[1] ?? "")
    }

    private static let qqContent = TextPattern(#"(?s)LyricContent="(.*?)"\s*/>"#)

    static func lyricsPlusLines(_ answer: JSONNode) -> [LyricLine] {
        LyricLine.numbered(answer["lyrics"].array.flatMap { row -> [LyricLine] in
            func piece(_ node: JSONNode) -> LyricPiece {
                let start = (node["time"].double ?? 0) / 1_000
                return LyricPiece(text: node["text"].string ?? "", start: start, end: start + (node["duration"].double ?? 0) / 1_000)
            }
            let singer = row["element", "singer"].string ?? "v1"
            let role: LyricLine.Role = ["", "v1", "v1000"].contains(singer) ? .lead : .duet
            let line = piece(row)
            let syllables = row["syllabus"].array
            if syllables.isEmpty { return [LyricLine(id: 0, text: line.text, start: line.start, end: line.end, role: role)] }
            return [
                LyricLine(pieces: syllables.filter { !$0["isBackground"].bool }.map(piece), start: line.start, end: line.end, role: role),
                LyricLine(pieces: syllables.filter { $0["isBackground"].bool }.map(piece), role: .background),
            ].compactMap(\.self)
        })
    }

    /// The best hit that is this very recording: the times of another cut would run away from the music.
    static func sameRecording(_ hits: [JSONNode], _ song: SongIdentity, _ read: (JSONNode) -> SongIdentity) -> JSONNode? {
        let rated = hits.compactMap { hit -> (hit: JSONNode, score: Int)? in
            let found = read(hit)
            guard song.duration == 0 || found.duration == 0 || abs(song.duration - found.duration) <= 8 else { return nil }
            return SongMatcher.score(found, for: song).map { (hit, $0) }
        }
        return rated.max { $0.score < $1.score }?.hit
    }

    /// An empty node when the server doesn't know the song.
    private static func json(_ address: String, _ query: [String: String], _ fetch: ServiceFetch) async throws -> JSONNode {
        JSONNode(try await LyricsRequest.data(from: address, query, fetch) ?? Data())
    }
}
