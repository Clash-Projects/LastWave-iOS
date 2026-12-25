import Foundation

struct YouTubeCatalog: MusicCatalog {
    private let tube: InnerTube
    /// Used for every request. The app's own catalogue has none, so that songs play the same with and without a login.
    private let session: YouTubeSession?
    /// Whose home page and playlists to show, when someone is signed in.
    private let listener: SessionBox?

    init(tube: InnerTube = .shared, session: YouTubeSession? = nil, listener: SessionBox? = nil) {
        self.tube = tube
        self.session = session
        self.listener = listener
    }

    // MARK: Home

    func home(continuation: String?) async throws -> HomePage {
        if let session = listener?.current {
            do {
                return try await YouTubeCatalog(tube: tube, session: session).home(continuation: continuation)
            } catch {
                try Task.checkCancellation()
                // A next page only fits the list it belongs to.
                if continuation != nil { throw error }
            }
        }
        let list: JSONNode
        if let continuation {
            list = try await post("browse", ["continuation": continuation])["continuationContents", "sectionListContinuation"]
        } else {
            list = Self.sections(try await browse("FEmusic_home"))
        }
        let rows = list["contents"].array
        guard !rows.isEmpty || continuation != nil else { throw LastWaveError.badResponse("YouTube Music sent an empty home page.") }
        return HomePage(
            shelves: MusicParser.unique(rows.compactMap { MusicParser.shelf($0["musicCarouselShelfRenderer"]) }),
            continuation: MusicParser.continuation(list, rows: rows)
        )
    }

    // MARK: Search

    func search(_ query: String, scope: SearchScope) async throws -> SearchResults {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return SearchResults() }
        var fields: InnerTube.Fields = ["query": query]
        if let filter = Self.filter(scope) { fields["params"] = filter }
        let root = try await post("search", fields)
        let sections = root["contents", "tabbedSearchResultsRenderer", "tabs"].array.first?["tabRenderer", "content", "sectionListRenderer", "contents"].array ?? []

        var results = SearchResults()
        var items: [CatalogItem] = []
        for section in sections {
            let card = section["musicCardShelfRenderer"]
            let rows = card.exists ? card["contents"].array
                : section["itemSectionRenderer", "contents"].array + section["musicShelfRenderer", "contents"].array
            var found = rows.compactMap { MusicParser.item($0, labelled: scope == .all) }
            if card.exists, results.topResult == nil {
                results.topResult = MusicParser.topResult(card)
                // Songs under an artist's card leave the artist out.
                if case .artist(let artist)? = results.topResult { found = found.map { Self.credit($0, to: artist) } }
            }
            items += found
        }
        for item in MusicParser.unique(items) {
            switch item {
            case .track(let track) where track.isVideo: results.videos.append(track)
            case .track(let track): results.tracks.append(track)
            case .album(let album): results.albums.append(album)
            case .artist(let artist): results.artists.append(artist)
            case .playlist(let playlist): results.playlists.append(playlist)
            }
        }
        return results
    }

    func suggestions(for query: String) async throws -> [String] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let root = try await post("music/get_search_suggestions", ["input": query])
        return root["contents"].all("searchSuggestionRenderer")
            .compactMap { $0["navigationEndpoint", "searchEndpoint", "query"].string }
    }

    private static func filter(_ scope: SearchScope) -> String? {
        switch scope {
        case .all: nil
        case .songs: "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
        case .videos: "EgWKAQIQAWoKEAkQBRAKEAMQBA=="
        case .albums: "EgWKAQIYAWoKEAkQBRAKEAMQBA=="
        case .artists: "EgWKAQIgAWoKEAkQBRAKEAMQBA=="
        case .playlists: "EgeKAQQoAEABagoQCRAFEAoQAxAE"
        }
    }

    // MARK: Album

    func album(id: String) async throws -> AlbumDetail {
        let root = try await browse(id)
        let header = Self.header(root)
        guard let title = MusicParser.text(header["title"]) else { throw LastWaveError.notFound("This album is not available.") }
        let subtitle = MusicParser.runs(header["subtitle"])
        let summary = AlbumSummary(
            id: id,
            title: title,
            artists: MusicParser.artists(MusicParser.runs(header["straplineTextOne"]) + subtitle.filter(\.isArtist), labelled: false),
            year: MusicParser.year(in: subtitle),
            artworkURL: MusicParser.artworkURL(header["thumbnail"]),
            isExplicit: MusicParser.hasExplicitBadge(header["subtitleBadges"])
        )
        let tracks = try await allTracks(in: Self.trackList(root))
        return AlbumDetail(summary: summary, tracks: tracks.map { Self.track($0, on: summary) }, description: Self.description(header))
    }

    /// Album rows leave out what the header already says.
    private static func track(_ track: Track, on album: AlbumSummary) -> Track {
        var track = track
        if track.artists.isEmpty { track.artists = album.artists }
        track.album = AlbumRef(id: album.id, title: album.title)
        track.artworkURL = album.artworkURL
        // YouTube often lists the music video's ID here, but the row stands for the album's song.
        track.isVideo = false
        return track
    }

    // MARK: Artist

    func artist(id: String) async throws -> ArtistDetail {
        let root = try await browse(id)
        let headers = ["musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer", "musicHeaderRenderer"].map { root["header", $0] }
        guard let header = headers.first(where: \.exists), let name = MusicParser.text(header["title"]) else { throw LastWaveError.notFound("This artist is not available.") }
        let summary = ArtistSummary(
            id: id, name: name, subtitle: MusicParser.text(header["monthlyListenerCount"]),
            artworkURL: MusicParser.artworkURL(header["thumbnail"], side: 1080)
        )

        let sections = Self.sections(root)["contents"].array
        let songs = sections.map { $0["musicShelfRenderer"] }.first(where: \.exists)
        let preview = MusicParser.tracks(songs?["contents"].array ?? [])
        let songsLink = Link(songs?["bottomEndpoint", "browseEndpoint"])
        async let allSongs = topTracks(songsLink)

        var shelves: [Shelf] = []
        var discographies: [(Int, Link)] = []
        for carousel in sections.map({ $0["musicCarouselShelfRenderer"] }) {
            guard let shelf = MusicParser.shelf(carousel) else { continue }
            let more = Link(carousel[
                "header", "musicCarouselShelfBasicHeaderRenderer", "moreContentButton", "buttonRenderer", "navigationEndpoint", "browseEndpoint"
            ])
            // Albums and singles show ten here and the rest behind "More".
            if let more, more.id.hasPrefix("MPAD") { discographies.append((shelves.count, more)) }
            shelves.append(shelf)
        }
        await withTaskGroup(of: (Int, [CatalogItem]).self) { group in
            for (index, link) in discographies {
                group.addTask { (index, await releases(link)) }
            }
            for await (index, items) in group where items.count > shelves[index].items.count {
                shelves[index].items = items
            }
        }
        for index in shelves.indices {
            shelves[index].items = shelves[index].items.map { Self.credit($0, to: summary) }
        }

        let tracks = await allSongs
        try Task.checkCancellation()
        return ArtistDetail(
            summary: summary,
            description: MusicParser.text(header["description"]),
            topTracks: tracks.count > preview.count ? tracks : preview,
            shelves: shelves
        )
    }

    private struct Link: Sendable {
        var id: String
        var params: String?

        init?(_ endpoint: JSONNode?) {
            guard let endpoint, let id = endpoint["browseId"].string else { return nil }
            self.id = id
            params = endpoint["params"].string
        }
    }

    /// The first page of the artist's own top songs list; the artist page itself has only five, without lengths.
    private func topTracks(_ link: Link?) async -> [Track] {
        guard let link, let root = try? await browse(link.id, params: link.params) else { return [] }
        return MusicParser.tracks(Self.trackList(root)["contents"].array)
    }

    // shortcut: first page only, follow the grid's continuation if an artist turns up with more releases than it holds.
    private func releases(_ link: Link) async -> [CatalogItem] {
        guard let root = try? await browse(link.id, params: link.params) else { return [] }
        return MusicParser.unique(root["contents"].all("gridRenderer").first?["items"].array.compactMap { MusicParser.item($0) } ?? [])
    }

    /// Names the artist on items that leave it out because the page already says it.
    private static func credit(_ item: CatalogItem, to artist: ArtistSummary) -> CatalogItem {
        let names = [ArtistRef(id: artist.id, name: artist.name)]
        switch item {
        case .track(var track) where track.artists.isEmpty:
            track.artists = names
            return .track(track)
        case .album(var album) where album.artists.isEmpty:
            album.artists = names
            return .album(album)
        default:
            return item
        }
    }

    // MARK: Playlist and radio

    func playlist(id: String) async throws -> PlaylistDetail {
        // The home page leads to liked songs, private playlists and mixes that only their owner can open.
        if let session = listener?.current {
            do {
                return try await YouTubeCatalog(tube: tube, session: session).playlist(id: id)
            } catch {
                try Task.checkCancellation()
            }
        }
        // Mixes are endless queues without a page of their own; only YouTube's edited RDCLAK lists have one.
        if id.hasPrefix("RD"), !id.hasPrefix("RDCLAK") { return try await mix(id) }
        let root = try await browse(id.hasPrefix("VL") ? id : "VL\(id)")
        let header = Self.header(root)
        guard let title = MusicParser.text(header["title"]) else { throw LastWaveError.notFound("This playlist is not available.") }
        let author = header["facepile", "avatarStackViewModel", "text", "content"].string ?? MusicParser.text(header["straplineTextOne"])
        let subtitle = [author, MusicParser.text(header["secondSubtitle"])].compactMap(\.self).joined(separator: " • ")
        return PlaylistDetail(
            summary: PlaylistSummary(
                id: id, title: title, subtitle: subtitle.isEmpty ? nil : subtitle, artworkURL: MusicParser.artworkURL(header["thumbnail"])
            ),
            tracks: try await allTracks(in: Self.trackList(root)),
            description: Self.description(header)
        )
    }

    func radio(for track: Track) async throws -> [Track] {
        let queue = try await loadQueue(["videoId": track.id, "playlistId": "RDAMVM\(track.id)"])
        return queue.tracks.filter { $0.id != track.id }
    }

    /// What YouTube Music knows about one song.
    func track(id: Track.ID) async throws -> Track? {
        try await loadQueue(["videoId": id]).tracks.first { $0.id == id }
    }

    private func mix(_ id: String) async throws -> PlaylistDetail {
        let queue = try await loadQueue(["playlistId": id])
        guard let first = queue.tracks.first else { throw LastWaveError.notFound("This mix is not available.") }
        return PlaylistDetail(
            summary: PlaylistSummary(id: id, title: queue.title ?? first.title, artworkURL: first.artworkURL), tracks: queue.tracks
        )
    }

    private func loadQueue(_ fields: InnerTube.Fields) async throws -> (title: String?, tracks: [Track]) {
        let extra: InnerTube.Fields = ["params": "wAEB", "isAudioOnly": true]
        let root = try await post("next", fields.merging(extra) { $1 })
        let panel = root["contents"].all("playlistPanelRenderer").first
        let tracks = panel?["contents"].array.compactMap(MusicParser.queueTrack) ?? []
        return (MusicParser.text(root["contents"].all("musicQueueHeaderRenderer").first?["subtitle"]), MusicParser.unique(tracks))
    }

    // MARK: Requests

    func post(_ endpoint: String, _ fields: InnerTube.Fields, namesDays: Bool = false, attempts: Int = 2) async throws -> JSONNode {
        JSONNode(try await tube.post(endpoint, fields, session: session, namesDays: namesDays, attempts: attempts))
    }

    func browse(_ id: String, params: String? = nil, namesDays: Bool = false) async throws -> JSONNode {
        var fields: InnerTube.Fields = ["browseId": id]
        if let params { fields["params"] = params }
        let root = try await post("browse", fields, namesDays: namesDays)
        if root["contents"].exists { return root }
        // An empty page means a worn-out visitor session as often as a dead ID.
        await tube.forgetVisitor()
        return try await post("browse", fields, namesDays: namesDays)
    }

    /// Follows a list to its end. A page that keeps failing leaves the songs loaded so far.
    private func allTracks(in list: JSONNode) async throws -> [Track] {
        MusicParser.tracks(try await allRows(in: list, mustBeComplete: false))
    }

    private func allRows(in list: JSONNode, mustBeComplete: Bool) async throws -> [JSONNode] {
        var rows = list["contents"].array + list["items"].array
        var all = rows
        var token = MusicParser.continuation(list, rows: rows)
        var seen = Set<String>()
        while let current = token, seen.count < 600, seen.insert(current).inserted {
            let page: JSONNode
            do {
                page = try await post("browse", ["continuation": current], attempts: 3)
            } catch {
                try Task.checkCancellation()
                if mustBeComplete { throw error }
                break
            }
            let shelf = ["musicPlaylistShelfContinuation", "musicShelfContinuation", "gridContinuation"]
                .map { page["continuationContents", $0] }.first(where: \.exists)
            rows = shelf.map { $0["contents"].array + $0["items"].array }
                ?? page["onResponseReceivedActions"].array.flatMap { $0["appendContinuationItemsAction", "continuationItems"].array }
            all += rows
            token = MusicParser.continuation(shelf ?? page, rows: rows)
        }
        if mustBeComplete, token != nil { throw LastWaveError.badResponse("YouTube Music sent only a part of this playlist.") }
        return all
    }

    // MARK: The signed-in library

    func savedPlaylists() async throws -> [PlaylistSummary] {
        let root = try await signedInPage("FEmusic_liked_playlists")
        guard let grid = root["contents"].all("gridRenderer").first else { return [] }
        return MusicParser.unique(try await allRows(in: grid, mustBeComplete: false).compactMap { row -> PlaylistSummary? in
            // Liked songs have their own place, and episodes saved for later are not songs.
            guard case .playlist(let playlist)? = MusicParser.item(row), ![YouTubeLibrary.likedID, "SE"].contains(playlist.id) else { return nil }
            return playlist
        })
    }

    /// Everything a sync has to know. Throws rather than leave songs out, which would look like they were removed.
    func editablePlaylist(id: String) async throws -> EditablePlaylist {
        let root = try await signedInPage(id.hasPrefix("VL") ? id : "VL\(id)")
        guard let title = MusicParser.text(Self.header(root)["title"]) else { throw LastWaveError.notFound("This playlist is not available.") }
        let rows = try await allRows(in: Self.trackList(root), mustBeComplete: true).map { $0["musicResponsiveListItemRenderer"] }.filter(\.exists)
        let entries = rows.compactMap { row -> EditablePlaylist.Entry? in
            guard let id = row["playlistItemData", "videoId"].string, let track = MusicParser.song(row) else { return nil }
            return .init(track: track, entryID: id == track.id ? row["playlistItemData", "playlistSetVideoId"].string : nil)
        }
        return EditablePlaylist(
            title: title,
            isOwn: !root.all("musicEditablePlaylistDetailHeaderRenderer").isEmpty,
            entries: entries,
            hasUnreadableRows: entries.count < rows.count
        )
    }

    /// What the account played last, newest first.
    func history() async throws -> [HistoryGroup] {
        Self.sections(try await signedInPage("FEmusic_history", namesDays: true))["contents"].array.compactMap { section in
            let shelf = section["musicShelfRenderer"]
            return MusicParser.text(shelf["title"]).map { HistoryGroup(title: $0, tracks: MusicParser.tracks(shelf["contents"].array)) }
        }
    }

    private func signedInPage(_ id: String, namesDays: Bool = false) async throws -> JSONNode {
        let root = try await browse(id, namesDays: namesDays)
        // YouTube answers a worn-out login with the page everyone sees.
        let marks = root["responseContext", "serviceTrackingParams"].all("params").flatMap(\.array)
        if marks.contains(where: { $0["key"].string == "logged_in" && $0["value"].string == "0" }) { throw LastWaveError.http(status: 401) }
        return root
    }

    // MARK: Page layout

    static func sections(_ root: JSONNode) -> JSONNode {
        let tab = root["contents", "singleColumnBrowseResultsRenderer", "tabs"].array.first
        return tab?["tabRenderer", "content", "sectionListRenderer"] ?? root["contents", "sectionListRenderer"]
    }

    static func header(_ root: JSONNode) -> JSONNode {
        let page = root["contents", "twoColumnBrowseResultsRenderer", "tabs"].all("musicResponsiveHeaderRenderer").first
        return page ?? root["header", "musicDetailHeaderRenderer"]
    }

    static func description(_ header: JSONNode) -> String? {
        MusicParser.text(header["description", "musicDescriptionShelfRenderer", "description"])
    }

    /// The songs of an album or playlist page.
    private static func trackList(_ root: JSONNode) -> JSONNode {
        let columns = root["contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer"]
        let rows = (columns.exists ? columns : sections(root))["contents"].array
        return rows.lazy.flatMap { [$0["musicPlaylistShelfRenderer"], $0["musicShelfRenderer"]] }.first(where: \.exists) ?? root["none"]
    }
}

/// The songs of one day or longer period. The title is YouTube's: "Yesterday", "Last week", "November 2026".
struct HistoryGroup: Sendable {
    var title: String
    var tracks: [Track]
}

struct EditablePlaylist: Sendable {
    struct Entry: Sendable {
        var track: Track
        /// Names this one row, which YouTube wants when it is removed.
        var entryID: String?
    }

    var title: String
    /// Made by this account, so it can be changed.
    var isOwn: Bool
    var entries: [Entry]
    /// Some songs, such as those no longer available, could not be read. They are still in the playlist.
    var hasUnreadableRows = false
}
