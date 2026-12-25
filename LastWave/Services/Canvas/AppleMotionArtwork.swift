import Foundation

/// Moving covers from Apple Music's public web player. Needs no account.
actor AppleMotionArtwork {
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    private static let site = "https://music.apple.com"

    private let fetch: ServiceFetch
    private let storefront: String
    private var pass: (token: String, expires: Date)?
    /// Not worth asking before then.
    private var pausedUntil = Date.distantPast

    init(fetch: @escaping ServiceFetch, region: String?) {
        self.fetch = fetch
        storefront = region.flatMap { $0.count == 2 ? $0.lowercased() : nil } ?? "us"
    }

    func canvas(for track: Track) async throws -> CanvasLoop? {
        let song = SongIdentity(track)
        let term = [track.primaryArtist, track.title, track.album?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        let hits = try await catalog("search", ["term": term, "types": "songs", "limit": "10"])["results", "songs", "data"].array
        let rated = hits.compactMap { hit -> (album: String, score: Int)? in
            let about = hit["attributes"]
            let found = SongIdentity(
                title: about["name"].string ?? "", artist: about["artistName"].string ?? "", album: about["albumName"].string ?? "",
                duration: (about["durationInMillis"].double ?? 0) / 1_000
            )
            guard !Self.isCompilation(found.album), let score = SongMatcher.score(found, for: song),
                  let album = about["url"].string.flatMap(Self.albumID) else { return nil }
            return (album, score)
        }
        // The loop belongs to an album, and often only one edition of it has one.
        let albums = MusicParser.uniqueValues(rated.sorted { $0.score > $1.score }.map(\.album))
        for album in albums.prefix(3) {
            let videos = try await catalog("albums/\(album)", ["extend": "editorialVideo"])["data"].array.first?["attributes", "editorialVideo"]
            for name in ["motionDetailSquare", "motionSquareVideo1x1"] {
                if let url = videos?[name, "video"].string.flatMap(URL.init(string:)), url.scheme == "https" { return CanvasLoop(url: url, isTall: false) }
            }
        }
        return nil
    }

    /// Covers of mixes and hit lists say nothing about the song.
    private static func isCompilation(_ album: String) -> Bool {
        ["playlist", "set list", "essentials", "dj mix", "apple music", "today's hits", "today’s hits"].contains { album.localizedCaseInsensitiveContains($0) }
    }

    static func albumID(in address: String) -> String? {
        URL(string: address)?.pathComponents.last.flatMap { $0.allSatisfy(\.isNumber) && !$0.isEmpty ? $0 : nil }
    }

    private func catalog(_ path: String, _ query: [String: String]) async throws -> JSONNode {
        var parts = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/\(path)")
        parts?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts?.url, let token = try await currentToken() else { return JSONNode(Data()) }
        let (data, response) = try await get(url, token: token)
        if response.statusCode == 401 { pass = nil }
        guard response.statusCode == 200 else { throw LastWaveError.http(status: response.statusCode) }
        return JSONNode(data)
    }

    private func get(_ url: URL, token: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(Self.site, forHTTPHeaderField: "Origin")
            request.setValue(Self.site + "/", forHTTPHeaderField: "Referer")
        }
        return try await fetch(request)
    }

    /// The pass the web player gives every visitor.
    private func currentToken() async throws -> String? {
        if let pass, pass.expires.timeIntervalSinceNow > 60 { return pass.token }
        guard pausedUntil < .now, let entry = URL(string: Self.site + "/us/new") else { return nil }
        let page = String(decoding: try await get(entry).0, as: UTF8.self)
        let scripts = MusicParser.uniqueValues(page.matches(of: /\/assets\/index[A-Za-z0-9_~.\-]*\.js/).map { String($0.output) })
        for path in scripts.prefix(3) {
            guard let url = URL(string: Self.site + path), let (script, response) = try? await get(url), response.statusCode == 200 else { continue }
            if let found = Self.token(in: script) {
                pass = found
                return found.token
            }
        }
        try Task.checkCancellation()
        // Apple changed its page. Asking for it again with every song helps nobody.
        pausedUntil = .now.addingTimeInterval(30 * 60)
        return nil
    }

    /// Looks for three parts joined by dots, without turning millions of bytes into a string.
    static func token(in script: Data) -> (token: String, expires: Date)? {
        var rest = script[...]
        while let mark = rest.range(of: Data("eyJ".utf8)) {
            rest = script[mark.upperBound...]
            let text = String(decoding: script[mark.lowerBound...].prefix(1_500), as: UTF8.self)
            guard let token = text.prefixMatch(of: /eyJ[A-Za-z0-9_\-]+\.(eyJ[A-Za-z0-9_\-]+)\.[A-Za-z0-9_\-]+/) else { continue }
            var claims = String(token.output.1).replacing("-", with: "+").replacing("_", with: "/")
            claims += String(repeating: "=", count: (4 - claims.count % 4) % 4)
            guard let data = Data(base64Encoded: claims), let expiry = JSONNode(data)["exp"].double, expiry > Date.now.timeIntervalSince1970 + 60
            else { continue }
            return (String(token.output.0), Date(timeIntervalSince1970: expiry))
        }
        return nil
    }
}
