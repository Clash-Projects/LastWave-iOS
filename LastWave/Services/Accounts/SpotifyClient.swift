import CryptoKit
import Foundation

/// Reads a signed-in Spotify library the way Spotify's web player does. The login is the web player's `sp_dc` cookie.
actor SpotifyClient {
    /// What the web player's script says about itself. All of it changes when Spotify rebuilds the player.
    struct Player: Sendable {
        var secret: String
        var secretVersion: Int
        /// Names of requests and the codes they go by.
        var queries: [String: String]
    }

    private struct Token {
        var value: String
        var expires: Date
        var isFresh: Bool { expires.timeIntervalSinceNow > 60 }
    }

    private static let origin = "https://open.spotify.com"
    private static let userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    private static let appVersion = "1.2.62.476.g2ad6e7f3"

    private let cookie: String
    private let fetch: ServiceFetch
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var player: (value: Player, readAt: Date)?
    private var access: Token?
    private var client: Token?
    private var signingIn: Task<String, any Error>?

    init(
        cookie: String,
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 20, totalTimeout: 60),
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.cookie = cookie
        self.fetch = fetch
        self.sleep = sleep
    }

    // MARK: Library

    func account() async throws -> MusicAccount {
        _ = try await accessToken()
        // The name is a nicety: a login that works without it is still a login.
        let profile = try? await query("profileAttributes", "{}")["data", "me", "profile"]
        return MusicAccount(
            service: .spotify,
            name: profile?["name"].string ?? "Spotify account",
            artworkURL: profile?["avatar", "sources"].array.first?["url"].string.flatMap(URL.init(string:))
        )
    }

    func playlists() async throws -> [PlaylistSummary] {
        var playlists: [PlaylistSummary] = []
        var offset = 0
        while true {
            let page = try await query("libraryV3", """
                {"filters":["Playlists"],"order":null,"textFilter":null,"features":[],"limit":50,"offset":\(offset),\
                "flatten":true,"folderUri":null,"includeFoldersWhenFlattening":true}
                """)["data", "me", "libraryV3"]
            let items = page["items"].array
            playlists += items.compactMap { Self.playlist($0["item", "data"]) }
            offset += items.count
            if items.isEmpty || offset >= page["totalCount"].int ?? 0 { return MusicParser.unique(playlists) }
        }
    }

    func likedSongs() async throws -> ImportedList {
        try await songs(title: "Spotify Liked Songs", pageSize: 50) { offset, limit in
            let page = try await self.query("fetchLibraryTracks", #"{"offset":\#(offset),"limit":\#(limit)}"#)["data", "me", "library", "tracks"]
            return (nil, page)
        }
    }

    func playlist(id: String) async throws -> ImportedList {
        try await songs(title: "Spotify Playlist", pageSize: 100) { offset, limit in
            let playlist = try await self.query("fetchPlaylist", """
                {"uri":"spotify:playlist:\(id)","offset":\(offset),"limit":\(limit),\
                "enableWatchFeedEntrypoint":false,"includeEpisodeContentRatingsV2":false}
                """)["data", "playlistV2"]
            guard playlist["content"].exists else { throw LastWaveError.notFound("Spotify doesn't show this playlist to you.") }
            return (playlist["name"].string, playlist["content"])
        }
    }

    private func songs(
        title: String, pageSize: Int, page: (_ offset: Int, _ limit: Int) async throws -> (title: String?, content: JSONNode)
    ) async throws -> ImportedList {
        var list = ImportedList(title: title, rows: [])
        var offset = 0
        while true {
            let (name, content) = try await page(offset, pageSize)
            if let name { list.title = name }
            // An answer without the count is no answer; taking it for the end would lose songs in silence.
            guard let total = content["totalCount"].int else { throw LastWaveError.badResponse("Spotify sent an unreadable answer.") }
            let items = content["items"].array
            list.rows += items.compactMap(Self.row)
            offset += items.count
            if offset >= total { return list }
            if items.isEmpty { throw LastWaveError.badResponse("Spotify stopped after \(offset) of \(total) songs. Try again in a moment.") }
        }
    }

    private static func playlist(_ data: JSONNode) -> PlaylistSummary? {
        guard let uri = data["uri"].string, uri.hasPrefix("spotify:playlist:") else { return nil }
        return PlaylistSummary(
            id: String(uri.dropFirst("spotify:playlist:".count)),
            title: data["name"].string ?? "Playlist",
            subtitle: data["ownerV2", "data", "name"].string,
            artworkURL: data["images", "items"].array.first?["sources"].array.first?["url"].string.flatMap(URL.init(string:))
        )
    }

    private static func row(_ item: JSONNode) -> ImportedRow? {
        [item["itemV2", "data"], item["track", "data"], item["track"]].first(where: \.exists).flatMap(song)
    }

    private static func song(_ song: JSONNode) -> ImportedRow? {
        // Podcast episodes have no artists.
        guard let title = song["name"].string, !title.isEmpty, song["artists"].exists else { return nil }
        let length = ["trackDuration", "duration"].lazy.compactMap { song[$0, "totalMilliseconds"].double }.first
        return ImportedRow(
            title: title,
            artist: song["artists", "items"].array.compactMap { $0["profile", "name"].string ?? $0["name"].string }.joined(separator: ", "),
            album: song["albumOfTrack", "name"].string,
            duration: length.map { $0 / 1_000 }
        )
    }

    // MARK: Canvas

    func canvas(for song: SongIdentity) async throws -> CanvasLoop? {
        guard let term = SongMatcher.queries(for: song).first else { return nil }
        let words = String(decoding: try JSONEncoder().encode(term), as: UTF8.self)
        let hits = try await query("assistedCurationSearch", #"{"term":\#(words),"offset":0,"limit":5,"numberOfTopResults":5}"#)
        let rated = hits["data", "searchV2", "tracksV2", "items"].array.compactMap { hit -> (uri: String, score: Int)? in
            let data = hit["item", "data"]
            guard let row = Self.song(data), let uri = data["uri"].string ?? data["id"].string.map({ "spotify:track:\($0)" }) else { return nil }
            let found = SongIdentity(title: row.title, artist: row.artist, album: row.album ?? "", duration: row.duration ?? 0)
            return SongMatcher.score(found, for: song).map { (uri, $0) }
        }
        guard let best = rated.max(by: { $0.score < $1.score }) else { return nil }
        let answer = try await query("canvas", #"{"trackUri":"\#(best.uri)"}"#, isPosted: true)["data", "trackUnion", "canvas", "url"].string
        guard let answer, let url = URL(string: answer), url.scheme == "https", url.pathExtension.lowercased() == "mp4" else { return nil }
        return CanvasLoop(url: url, isTall: true)
    }

    // MARK: Requests

    /// `variables` is JSON.
    func query(_ name: String, _ variables: String, isPosted: Bool = false) async throws -> JSONNode {
        // Codes from an older player often keep working for a while, so they are a second chance.
        let codes = [try? await currentPlayer().queries[name], Self.knownQueries[name]].compactMap(\.self)
        var refusal = LastWaveError.badResponse("Spotify changed something LastWave relies on.")
        for code in MusicParser.uniqueValues(codes) {
            guard let request = Self.request(name, variables, code: code, isPosted: isPosted) else { break }
            let answer = JSONNode(try await send(request))
            if answer["data"].exists { return answer }
            if let message = answer["errors"].array.first?["message"].string, !message.contains("PersistedQuery") {
                refusal = .badResponse("Spotify couldn't answer: \(message)")
            }
        }
        throw refusal
    }

    /// The player posts to a newer address what its own old one doesn't know.
    private static func request(_ name: String, _ variables: String, code: String, isPosted: Bool) -> URLRequest? {
        let extensions = #"{"persistedQuery":{"version":1,"sha256Hash":"\#(code)"}}"#
        guard var address = URLComponents(string: "https://api-partner.spotify.com/pathfinder/\(isPosted ? "v2" : "v1")/query") else { return nil }
        if !isPosted {
            address.queryItems = [
                URLQueryItem(name: "operationName", value: name), URLQueryItem(name: "variables", value: variables),
                URLQueryItem(name: "extensions", value: extensions),
            ]
        }
        guard let url = address.url else { return nil }
        var request = URLRequest(url: url)
        if isPosted {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"operationName":"\#(name)","variables":\#(variables),"extensions":\#(extensions)}"#.utf8)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var failures = 0
        while true {
            var request = request
            request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
            request.setValue(await clientToken(), forHTTPHeaderField: "Client-Token")
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await fetch(request)
            switch response.statusCode {
            case 200..<300: return data
            case 401 where failures == 0: access = nil
            case 429, 500...:
                guard failures < 3 else { throw LastWaveError.http(status: response.statusCode) }
                let asked = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 0
                try await sleep(min(max(asked, Double(1 << failures)), 15))
            default: throw LastWaveError.http(status: response.statusCode)
            }
            failures += 1
        }
    }

    // MARK: Signing in

    func accessToken() async throws -> String {
        if let access, access.isFresh { return access.value }
        if let signingIn { return try await signingIn.value }
        let task = Task { try await signIn() }
        signingIn = task
        defer { signingIn = nil }
        return try await task.value
    }

    private func signIn() async throws -> String {
        let player = try await currentPlayer()
        let now = Date.now
        let serverTime = try? await JSONNode(get("api/server-time"))["serverTime"].double
        let code = Self.oneTimeCode(secret: player.secret, at: now)
        let serverCode = Self.oneTimeCode(secret: player.secret, at: serverTime.map(Date.init(timeIntervalSince1970:)) ?? now)
        var isSignedOut = false
        for reason in ["transport", "init"] {
            let path = "api/token?reason=\(reason)&productType=web-player&totp=\(code)&totpServer=\(serverCode)&totpVer=\(player.secretVersion)"
            guard let answer = try? JSONNode(await get(path)) else { continue }
            if answer["isAnonymous"].bool { isSignedOut = true; continue }
            // Much shorter values are placeholders that open nothing.
            guard let value = answer["accessToken"].string, value.count >= 100 else { continue }
            let expires = answer["accessTokenExpirationTimestampMs"].double.map { Date(timeIntervalSince1970: $0 / 1_000) }
            access = Token(value: value, expires: expires ?? now.addingTimeInterval(3_000))
            return value
        }
        try Task.checkCancellation()
        throw isSignedOut ? LastWaveError.http(status: 401) : LastWaveError.badResponse("Spotify didn't answer the sign-in. Try again in a moment.")
    }

    private func get(_ path: String) async throws -> Data {
        guard let url = URL(string: "\(Self.origin)/\(path)") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        for (name, value) in [
            "User-Agent": Self.userAgent, "Accept": "application/json", "Cookie": "sp_dc=\(cookie)", "App-Platform": "WebPlayer",
            "Spotify-App-Version": Self.appVersion, "Origin": Self.origin, "Referer": Self.origin + "/",
        ] { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await fetch(request)
        guard response.statusCode == 200 else { throw LastWaveError.http(status: response.statusCode) }
        return data
    }

    /// Nil when Spotify gives none; most requests work without it.
    private func clientToken() async -> String? {
        if let client, client.isFresh { return client.value }
        guard let url = URL(string: "https://clienttoken.spotify.com/v1/clienttoken") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = Data("""
            {"client_data":{"client_version":"\(Self.appVersion)","client_id":"d8a5ed958d274c2e8ee717e6a4b0971d","js_sdk_data":\
            {"device_brand":"unknown","device_model":"unknown","os":"windows","os_version":"NT 10.0",\
            "device_id":"\(UUID().uuidString.lowercased())","device_type":"computer"}}}
            """.utf8)
        guard let (data, response) = try? await fetch(request), response.statusCode == 200 else { return nil }
        let granted = JSONNode(data)["granted_token"]
        guard let value = granted["token"].string else { return nil }
        client = Token(value: value, expires: .now.addingTimeInterval(granted["expires_after_seconds"].double ?? 7_200))
        return value
    }

    /// The six digits an authenticator app would show, for the secret hidden in the player.
    static func oneTimeCode(secret: String, at date: Date) -> String {
        let digits = secret.unicodeScalars.enumerated().map { index, letter in String(Int(letter.value) ^ (index % 33 + 9)) }.joined()
        let step = withUnsafeBytes(of: UInt64(max(0, date.timeIntervalSince1970) / 30).bigEndian) { Data($0) }
        let hash = Array(HMAC<Insecure.SHA1>.authenticationCode(for: step, using: SymmetricKey(data: Data(digits.utf8))))
        let start = Int(hash[hash.count - 1] & 0x0F)
        let number = hash[start..<start + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        return String(format: "%06u", number % 1_000_000)
    }

    // MARK: The web player

    private func currentPlayer() async throws -> Player {
        if let player, player.readAt.timeIntervalSinceNow > -6 * 3_600 { return player.value }
        let page = String(decoding: try await script(at: Self.origin + "/"), as: UTF8.self)
        let addresses = page.matches(of: /https:\/\/open\.spotifycdn\.com\/cdn\/build\/web-player\/[A-Za-z0-9._~\-]+\.m?js/).map { String($0.output) }
        for address in MusicParser.uniqueValues(addresses).prefix(4) {
            guard let data = try? await script(at: address), let found = Self.player(in: data) else { continue }
            player = (found, .now)
            return found
        }
        try Task.checkCancellation()
        throw LastWaveError.badResponse("Spotify changed something LastWave relies on.")
    }

    private func script(at address: String) async throws -> Data {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        // No cookie: these files are the same for everyone.
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetch(request)
        guard response.statusCode == 200 else { throw LastWaveError.http(status: response.statusCode) }
        return data
    }

    /// Looks for a few marks only: the script has more than five million letters.
    static func player(in script: Data) -> Player? {
        // The newest of several secrets counts. Either kind of quote can surround it and the other can be inside.
        var newest: (secret: String, version: Int)?
        var rest = script[...]
        while let mark = rest.range(of: Data("secret:".utf8)) {
            let near = String(decoding: script[mark.lowerBound...].prefix(400), as: UTF8.self)
            if let match = near.prefixMatch(of: /secret:\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")\s*,\s*version:\s*(\d+)/),
               let raw = match.output.1 ?? match.output.2, let version = Int(match.output.3), version > newest?.version ?? -1 {
                newest = (unescaped(raw), version)
            }
            rest = script[mark.upperBound...]
        }
        guard let newest else { return nil }
        var queries: [String: String] = [:]
        for name in knownQueries.keys {
            guard let mark = script.range(of: Data("\"\(name)\",\"query\",\"".utf8)) else { continue }
            let code = String(decoding: script[mark.upperBound...].prefix(64), as: UTF8.self)
            if code.count == 64, code.allSatisfy(\.isHexDigit) { queries[name] = code }
        }
        return Player(secret: newest.secret, secretVersion: newest.version, queries: queries)
    }

    private static func unescaped(_ text: Substring) -> String {
        var result = ""
        var isEscape = false
        for letter in text {
            if isEscape {
                result.append(letter == "n" ? "\n" : letter == "r" ? "\r" : letter == "t" ? "\t" : letter)
                isEscape = false
            } else if letter == "\\" {
                isEscape = true
            } else {
                result.append(letter)
            }
        }
        return result
    }

    private static let knownQueries = [
        "fetchPlaylist": "21ea11a6ac75a5f3e01fd365d29c18e0a4a8b7dc09f89bbb5d73910190c6acaf",
        "libraryV3": "390c78e5b951029bad359785e69b07b536a509c581cbcd0aded5e5067f187455",
        "fetchLibraryTracks": "087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240",
        "profileAttributes": "08ffb4730af3746e04a8301396f20875dbbce10c75243803091a9274eacc8ac0",
        "assistedCurationSearch": "f78953bf9207d73493c27284103f5aeb6e728876d5793851bf79bc706127ff70",
        "canvas": "575138ab27cd5c1b3e54da54d0a7cc8d85485402de26340c2145f0f6bb5e7a9f",
    ]
}
