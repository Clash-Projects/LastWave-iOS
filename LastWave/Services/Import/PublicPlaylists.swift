import Foundation

/// Reads the pages Spotify and Apple Music show to anyone who has the link.
struct PublicPlaylists: Sendable {
    /// Both pages stop there.
    private static let pageLimit = 100
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    var fetch: ServiceFetch = ServiceHTTP.live(idleTimeout: 20, totalTimeout: 60)

    func spotify(id: String) async throws -> ImportedList {
        guard let url = URL(string: "https://open.spotify.com/embed/playlist/\(id)") else { throw URLError(.badURL) }
        return try Self.spotify(page: await page(url).data)
    }

    func appleMusic(_ url: URL) async throws -> ImportedList { try Self.appleMusic(page: await page(url).data) }

    /// Where a short link leads.
    func target(of url: URL) async throws -> PlaylistLink? {
        let (data, address) = try await page(url)
        if let address, let link = PlaylistLink(address.absoluteString), link != .short(address) { return link }
        // Some short links open a page that forwards by script.
        return String(decoding: data, as: UTF8.self).firstMatch(of: /open\.spotify\.com\/(?:intl-[a-z]+\/)?playlist\/([A-Za-z0-9]{16,30})/)
            .map { .spotify(id: String($0.output.1)) }
    }

    private func page(_ url: URL) async throws -> (data: Data, address: URL?) {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await fetch(request)
        guard response.statusCode == 200 else {
            throw response.statusCode == 404
                ? LastWaveError.notFound("This playlist is private or no longer there.") : LastWaveError.http(status: response.statusCode)
        }
        return (data, response.url)
    }

    static func spotify(page: Data) throws -> ImportedList {
        let list = script("__NEXT_DATA__", in: page)["props", "pageProps", "state", "data", "entity"]
        let rows = list["trackList"].array.compactMap { song -> ImportedRow? in
            guard song["uri"].string?.hasPrefix("spotify:track:") == true, let title = song["title"].string else { return nil }
            return ImportedRow(
                title: clean(title), artist: clean(song["subtitle"].string ?? ""), duration: song["duration"].double.map { $0 / 1_000 }
            )
        }
        guard !rows.isEmpty else { throw LastWaveError.notFound("This playlist is private, empty or no longer there.") }
        return ImportedList(title: clean(list["name"].string ?? "Spotify Playlist"), rows: rows, isCutShort: rows.count >= pageLimit)
    }

    static func appleMusic(page: Data) throws -> ImportedList {
        let root = script("serialized-server-data", in: page)
        let rows = root.all("items").flatMap(\.array).compactMap { song -> ImportedRow? in
            guard let title = song["title"].string, let artist = song["artistName"].string, song["duration"].exists else { return nil }
            return ImportedRow(title: clean(title), artist: clean(artist), duration: song["duration"].double.map { $0 / 1_000 })
        }
        guard !rows.isEmpty else { throw LastWaveError.notFound("This playlist is private, empty or no longer there.") }
        let title = script("schema:music-playlist", in: page)["name"].string
        return ImportedList(title: clean(title ?? "Apple Music Playlist"), rows: rows, isCutShort: rows.count >= pageLimit)
    }

    /// The JSON inside `<script id="...">`.
    private static func script(_ id: String, in page: Data) -> JSONNode {
        guard let name = page.range(of: Data("id=\"\(id)\"".utf8)) ?? page.range(of: Data("id=\(id)".utf8)),
              let start = page[name.upperBound...].firstIndex(of: UInt8(ascii: ">")),
              let end = page[start...].range(of: Data("</script>".utf8)) else { return JSONNode(Data()) }
        return JSONNode(Data(page[page.index(after: start)..<end.lowerBound]))
    }

    /// Apple surrounds titles with invisible marks for the writing direction.
    private static func clean(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
            .replacing("\u{a0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
