import CryptoKit
import Foundation

/// An account with its keys. Lives in the Keychain and in memory, nowhere else.
struct ScrobbleLogin: Codable, Sendable {
    var account: ScrobbleAccount
    /// Last.fm's session key or ListenBrainz's user token.
    var token: String
    /// Last.fm only.
    var apiKey = ""
    var secret = ""
}

/// Its message is shown to the user, so it never holds what the server or the user sent.
struct ScrobbleFailure: LocalizedError {
    enum Kind: Equatable {
        /// The keys no longer work; only the user can fix it.
        case login
        /// This request will never be accepted.
        case refused
        /// Worth another try, after at least this many seconds.
        case later(TimeInterval)
    }

    var kind: Kind
    var message: String
    var errorDescription: String? { message }
}

extension Listen {
    /// Names as the services know them, without what video sites add.
    var cleaned: Listen {
        var listen = self
        let artist = Self.channelEnding.replacing(in: artist, with: "").trimmingCharacters(in: .whitespaces)
        let title = Self.videoTag.replacing(in: title, with: "").trimmingCharacters(in: .whitespaces)
        if !artist.isEmpty { listen.artist = artist }
        if !title.isEmpty { listen.title = title }
        return listen
    }

    private static let channelEnding = TextPattern(#"\s*-\s*topic\s*$|\s*vevo\s*$"#, ignoringCase: true)
    private static let videoTag = TextPattern(
        #"\s*[(\[](?:official\s*(?:music\s*)?video|official\s*audio|visualizer|audio|lyric\s*video|lyrics|hd|4k|remastered|hq)[)\]]"#,
        ignoringCase: true
    )
}

/// One page of a service's history.
struct ListenPage: Sendable {
    var listens: [Listen]
    /// Pass back for the next, older page; nil at the end.
    var next: Int?
}

enum LastFM {
    static let batchSize = 50
    private static let pageSize = 200

    // MARK: Sign-in

    static func requestToken(apiKey: String, secret: String, fetch: ServiceFetch) async throws -> String {
        let answer = try await call("auth.getToken", ["api_key": apiKey], secret: secret, fetch)
        guard let token = answer["token"].string, !token.isEmpty else { throw unreadable }
        return token
    }

    static func approvalPage(apiKey: String, token: String) -> URL? {
        var parts = URLComponents(string: "https://www.last.fm/api/auth/")
        parts?.queryItems = [URLQueryItem(name: "api_key", value: apiKey), URLQueryItem(name: "token", value: token)]
        return parts?.url
    }

    static func session(apiKey: String, secret: String, token: String, fetch: ServiceFetch) async throws -> ScrobbleLogin {
        let session = try await call("auth.getSession", ["api_key": apiKey, "token": token], secret: secret, fetch)["session"]
        guard let name = session["name"].string, let key = session["key"].string, !name.isEmpty, !key.isEmpty else { throw unreadable }
        return ScrobbleLogin(account: ScrobbleAccount(service: .lastFM, username: name), token: key, apiKey: apiKey, secret: secret)
    }

    // MARK: Plays

    static func nowPlaying(_ listen: Listen, login: ScrobbleLogin, fetch: ServiceFetch) async throws {
        var fields = ["artist": listen.artist, "track": listen.title]
        fields["album"] = listen.album
        if listen.duration > 0 { fields["duration"] = String(Int(listen.duration)) }
        _ = try await call("track.updateNowPlaying", fields, login, fetch)
    }

    /// Returns the plays that are done with; the others are over today's limit.
    static func scrobble(_ listens: [Listen], login: ScrobbleLogin, fetch: ServiceFetch) async throws -> [Listen] {
        var fields: [String: String] = [:]
        for (index, listen) in listens.enumerated() {
            fields["artist[\(index)]"] = listen.artist
            fields["track[\(index)]"] = listen.title
            fields["timestamp[\(index)]"] = String(Int(listen.startedAt.timeIntervalSince1970))
            fields["album[\(index)]"] = listen.album
            if listen.duration > 0 { fields["duration[\(index)]"] = String(Int(listen.duration)) }
        }
        let scrobbles = try await call("track.scrobble", fields, login, fetch)["scrobbles"]
        guard scrobbles.exists else { throw unreadable }
        // Codes 1 to 4 are final: names it filters out, and plays older than 14 days or from the future. Such plays
        // are done with, or they would be sent for ever. Only code 5, too many plays today, passes.
        let results = items(scrobbles["scrobble"])
        guard results.count == listens.count else { return listens }
        return zip(listens, results).filter { $1["ignoredMessage", "code"].int != 5 }.map(\.0)
    }

    static func listens(page: Int, from start: Date, to end: Date?, login: ScrobbleLogin, fetch: ServiceFetch) async throws -> ListenPage {
        var fields = [
            "user": login.account.username, "limit": String(pageSize), "page": String(page),
            "from": String(max(0, Int(start.timeIntervalSince1970))),
        ]
        fields["to"] = end.map { String(Int($0.timeIntervalSince1970) + 1) }
        let recent = try await call("user.getRecentTracks", fields, login, fetch)["recenttracks"]
        guard recent.exists else { throw unreadable }
        // The song playing right now comes without a date.
        let listens = items(recent["track"]).compactMap { track -> Listen? in
            guard let seconds = track["date", "uts"].double, let title = track["name"].string,
                  let artist = track["artist", "#text"].string ?? track["artist", "name"].string else { return nil }
            let cover = track["image"].array.last?["#text"].string
            return Listen(
                title: title, artist: artist, album: track["album", "#text"].string.flatMap { $0.isEmpty ? nil : $0 },
                // Last.fm's grey star for "no cover".
                artworkURL: cover.flatMap { $0.contains("2a96cbd8b46e442fc41c2b86b821562f") ? nil : URL(string: $0) },
                startedAt: Date(timeIntervalSince1970: seconds), duration: 0
            )
        }
        return ListenPage(listens: listens, next: page < recent["@attr", "totalPages"].int ?? 1 ? page + 1 : nil)
    }

    // MARK: Requests

    /// md5 over the sorted fields and the secret.
    static func signature(of fields: [String: String], secret: String) -> String {
        let text = fields.filter { !["format", "callback", "api_sig"].contains($0.key) }.sorted { $0.key < $1.key }
            .map { $0.key + $0.value }.joined() + secret
        return Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func call(_ method: String, _ fields: [String: String], _ login: ScrobbleLogin, _ fetch: ServiceFetch) async throws -> JSONNode {
        try await call(method, fields.merging(["api_key": login.apiKey, "sk": login.token]) { $1 }, secret: login.secret, fetch)
    }

    /// Always a POST, which keeps the keys out of addresses.
    private static func call(_ method: String, _ fields: [String: String], secret: String, _ fetch: ServiceFetch) async throws -> JSONNode {
        var fields = fields
        fields["method"] = method
        fields["api_sig"] = signature(of: fields, secret: secret)
        fields["format"] = "json"
        guard let url = URL(string: "https://ws.audioscrobbler.com/2.0/") else { throw unreadable }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&").utf8)

        let (answer, response) = try await ScrobbleRequest.send(request, fetch)
        // The code says more than the HTTP status that comes with it.
        if let code = answer["error"].int { throw failure(code, wait: ScrobbleRequest.wait(in: response)) }
        guard response.statusCode == 200 else { throw ScrobbleRequest.failure(of: response, service: .lastFM) }
        return answer
    }

    private static func failure(_ code: Int, wait: TimeInterval) -> ScrobbleFailure {
        switch code {
        case 4, 9: ScrobbleFailure(kind: .login, message: "Last.fm no longer accepts this login.")
        case 10, 26: ScrobbleFailure(kind: .login, message: "Last.fm doesn't accept this API key.")
        case 13: ScrobbleFailure(kind: .login, message: "This secret doesn't belong to the API key.")
        case 6, 7: ScrobbleFailure(kind: .refused, message: "Last.fm refused the request.")
        case 14: ScrobbleFailure(kind: .later(wait), message: "LastWave has no access yet. Allow it on Last.fm, then try again.")
        case 15: ScrobbleFailure(kind: .refused, message: "That took too long. Please start again.")
        case 29: ScrobbleFailure(kind: .later(wait), message: "Last.fm is busy. Please try again in a moment.")
        default: ScrobbleFailure(kind: .later(wait), message: "Last.fm couldn't answer. Please try again later.")
        }
    }

    private static var unreadable: ScrobbleFailure { ScrobbleFailure(kind: .later(0), message: "Last.fm sent an unreadable answer.") }

    /// Last.fm sends a list of one as the bare item.
    private static func items(_ node: JSONNode) -> [JSONNode] {
        node.array.isEmpty && node.exists ? [node] : node.array
    }

    private static func escape(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }
}

enum ListenBrainz {
    static let batchSize = 50
    private static let pageSize = 1_000

    static func login(token: String, fetch: ServiceFetch) async throws -> ScrobbleLogin {
        let answer = try await get("validate-token", token: token, fetch)
        guard answer["valid"].bool, let name = answer["user_name"].string, !name.isEmpty else {
            throw ScrobbleFailure(kind: .login, message: "ListenBrainz doesn't accept this token.")
        }
        return ScrobbleLogin(account: ScrobbleAccount(service: .listenBrainz, username: name), token: token)
    }

    static func nowPlaying(_ listen: Listen, login: ScrobbleLogin, fetch: ServiceFetch) async throws {
        var play = metadata(of: listen)
        play["listened_at"] = nil
        try await submit("playing_now", [play], login, fetch)
    }

    static func scrobble(_ listens: [Listen], login: ScrobbleLogin, fetch: ServiceFetch) async throws {
        try await submit(listens.count == 1 ? "single" : "import", listens.map(metadata), login, fetch)
    }

    /// `before` 0 starts at the newest play.
    static func listens(before: Int, login: ScrobbleLogin, fetch: ServiceFetch) async throws -> ListenPage {
        guard let name = login.account.username.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw unreadable }
        let limit = before > 0 ? "&max_ts=\(before)" : ""
        let payload = try await get("user/\(name)/listens?count=\(pageSize)\(limit)", token: login.token, fetch)["payload"]
        guard payload.exists else { throw unreadable }
        let listens = payload["listens"].array.compactMap { item -> Listen? in
            let song = item["track_metadata"]
            guard let seconds = item["listened_at"].double, let title = song["track_name"].string,
                  let artist = song["artist_name"].string else { return nil }
            let info = song["additional_info"]
            return Listen(
                title: title, artist: artist, album: song["release_name"].string, artworkURL: cover(song["mbid_mapping"]),
                startedAt: Date(timeIntervalSince1970: seconds),
                duration: info["duration_ms"].double.map { $0 / 1_000 } ?? info["duration"].double ?? 0
            )
        }
        // `max_ts` leaves its own second out, and a page can end in the middle of one.
        let next = (listens.last?.startedAt.timeIntervalSince1970).map { Int($0) + 1 }
        return ListenPage(listens: listens, next: next == before ? nil : next)
    }

    private static func cover(_ mapping: JSONNode) -> URL? {
        guard let release = mapping["caa_release_mbid"].string, let id = mapping["caa_id"].string else { return nil }
        return URL(string: "https://coverartarchive.org/release/\(release)/\(id)-250.jpg")
    }

    private static func metadata(of listen: Listen) -> [String: Any] {
        var info: [String: Any] = ["media_player": "LastWave", "submission_client": "LastWave iOS"]
        if listen.duration > 0 { info["duration_ms"] = Int(listen.duration * 1_000) }
        var song: [String: Any] = ["artist_name": listen.artist, "track_name": listen.title, "additional_info": info]
        song["release_name"] = listen.album
        return ["listened_at": Int(listen.startedAt.timeIntervalSince1970), "track_metadata": song]
    }

    private static func submit(_ kind: String, _ plays: [[String: Any]], _ login: ScrobbleLogin, _ fetch: ServiceFetch) async throws {
        guard var request = request("submit-listens", token: login.token) else { throw unreadable }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["listen_type": kind, "payload": plays])
        let answer = try await send(request, fetch)
        // A hotel's sign-in page also answers 200.
        guard answer["status"].string == "ok" else { throw unreadable }
    }

    private static func get(_ path: String, token: String, _ fetch: ServiceFetch) async throws -> JSONNode {
        guard let request = request(path, token: token) else { throw unreadable }
        return try await send(request, fetch)
    }

    private static func request(_ path: String, token: String) -> URLRequest? {
        guard let url = URL(string: "https://api.listenbrainz.org/1/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func send(_ request: URLRequest, _ fetch: ServiceFetch) async throws -> JSONNode {
        let (answer, response) = try await ScrobbleRequest.send(request, fetch)
        guard response.statusCode == 200 else { throw ScrobbleRequest.failure(of: response, service: .listenBrainz) }
        return answer
    }

    private static var unreadable: ScrobbleFailure { ScrobbleFailure(kind: .later(0), message: "ListenBrainz sent an unreadable answer.") }
}

private enum ScrobbleRequest {
    static func send(_ request: URLRequest, _ fetch: ServiceFetch) async throws -> (JSONNode, HTTPURLResponse) {
        var request = request
        request.setValue("LastWave-iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetch(request)
        return (JSONNode(data), response)
    }

    static func failure(of response: HTTPURLResponse, service: ScrobbleService) -> ScrobbleFailure {
        switch response.statusCode {
        case 400 where service == .listenBrainz: ScrobbleFailure(kind: .refused, message: "ListenBrainz refused the request.")
        case 401 where service == .listenBrainz: ScrobbleFailure(kind: .login, message: "ListenBrainz no longer accepts this token.")
        default: ScrobbleFailure(kind: .later(wait(in: response)), message: "\(service.title) couldn't answer. Please try again later.")
        }
    }

    /// How long the service asks to be left alone, at most a day.
    static func wait(in response: HTTPURLResponse) -> TimeInterval {
        let named = ["X-RateLimit-Reset-In", "Retry-After"].lazy.compactMap { response.value(forHTTPHeaderField: $0).flatMap(Double.init) }.first
        return min(max(named ?? 0, 0), 86_400)
    }
}
