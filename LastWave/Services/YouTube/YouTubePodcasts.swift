import Foundation

extension YouTubeCatalog: PodcastCatalog {
    private enum Filter {
        static let shows = "EgWKAQJQAWoSEBEQAxAQEAUQChAOEAkQBBAV"
        static let episodes = "EgWKAQJIAWoSEBEQAxAQEAUQChAOEAkQBBAV"
    }

    func podcastShelves() async throws -> [PodcastShelf] {
        let shelves = Self.sections(try await browse("FEmusic_podcasts"))["contents"].array.compactMap {
            PodcastParser.shelf($0["musicCarouselShelfRenderer"])
        }
        guard !shelves.isEmpty else { throw LastWaveError.badResponse("YouTube Music sent no podcasts.") }
        return MusicParser.unique(shelves)
    }

    func podcast(_ show: PodcastShow) async throws -> PodcastPage {
        let root = try await browse(show.id)
        let header = Self.header(root)
        var show = show
        show.title = MusicParser.text(header["title"]) ?? show.title
        show.publisher = MusicParser.text(header["straplineTextOne"]) ?? show.publisher
        show.artworkURL = show.artworkURL ?? MusicParser.artworkURL(header["thumbnail"])
        guard let list = root["contents"].all("musicShelfRenderer").first else { throw LastWaveError.notFound("This podcast is not available.") }
        return PodcastPage(show: show, about: Self.description(header), episodes: PodcastParser.episodes(list, of: show))
    }

    func episodes(of show: PodcastShow, continuation: String) async throws -> EpisodeList {
        PodcastParser.episodes(try await post("browse", ["continuation": continuation])["continuationContents", "musicShelfContinuation"], of: show)
    }

    func searchPodcasts(_ query: String) async throws -> PodcastShelf {
        async let shows = post("search", ["query": query, "params": Filter.shows])
        async let episodes = post("search", ["query": query, "params": Filter.episodes])
        let rows = try await (shows["contents"].all("musicResponsiveListItemRenderer"), episodes["contents"].all("musicResponsiveListItemRenderer"))
        return PodcastShelf(
            title: query, shows: MusicParser.unique(rows.0.compactMap(PodcastParser.foundShow)),
            episodes: MusicParser.unique(rows.1.compactMap(PodcastParser.foundEpisode))
        )
    }
}

enum PodcastParser {
    static func shelf(_ carousel: JSONNode) -> PodcastShelf? {
        guard let title = MusicParser.text(carousel["header", "musicCarouselShelfBasicHeaderRenderer", "title"]) else { return nil }
        let items = carousel["contents"].array
        let shelf = PodcastShelf(
            title: title, shows: MusicParser.unique(items.compactMap { show(card: $0["musicTwoRowItemRenderer"]) }),
            episodes: MusicParser.unique(items.compactMap { episode($0["musicMultiRowListItemRenderer"]) })
        )
        return shelf.shows.isEmpty && shelf.episodes.isEmpty ? nil : shelf
    }

    static func episodes(_ list: JSONNode, of show: PodcastShow) -> EpisodeList {
        let rows = list["contents"].array
        return EpisodeList(
            episodes: MusicParser.unique(rows.compactMap { episode($0["musicMultiRowListItemRenderer"], of: show) }),
            continuation: MusicParser.continuation(list, rows: rows)
        )
    }

    private static func show(card: JSONNode) -> PodcastShow? {
        show(
            id: card["navigationEndpoint", "browseEndpoint", "browseId"].string, title: card["title"], publisher: card["subtitle"],
            thumbnail: card["thumbnailRenderer"]
        )
    }

    static func foundShow(_ row: JSONNode) -> PodcastShow? {
        let cells = columns(of: row)
        guard let title = cells.first else { return nil }
        return show(
            id: row["navigationEndpoint", "browseEndpoint", "browseId"].string, title: title, publisher: cells.dropFirst().first, thumbnail: row["thumbnail"]
        )
    }

    private static func show(id: String?, title: JSONNode, publisher: JSONNode?, thumbnail: JSONNode) -> PodcastShow? {
        guard let id, isShow(id), let title = MusicParser.text(title) else { return nil }
        return PodcastShow(id: id, title: title, publisher: MusicParser.text(publisher), artworkURL: MusicParser.artworkURL(thumbnail))
    }

    private static func isShow(_ id: String) -> Bool { id.hasPrefix("MPSP") }

    /// `show` is the one whose page the row is on; elsewhere the row names it.
    private static func episode(_ row: JSONNode, of show: PodcastShow? = nil) -> PodcastEpisode? {
        let owner = show.map { PodcastRef(id: $0.id, title: $0.title) } ?? reference(MusicParser.runs(row["secondTitle"]))
        return episode(
            id: row["onTap", "watchEndpoint", "videoId"].string, title: row["title"], podcast: owner, byline: MusicParser.runs(row["subtitle"]),
            length: MusicParser.text(row["playbackProgress", "musicPlaybackProgressRenderer", "durationText"]),
            thumbnail: row["thumbnail"], about: MusicParser.text(row["description"])
        )
    }

    static func foundEpisode(_ row: JSONNode) -> PodcastEpisode? {
        let cells = columns(of: row)
        guard let title = cells.first else { return nil }
        let byline = cells.dropFirst().first.map(MusicParser.runs) ?? []
        return episode(
            id: row["playlistItemData", "videoId"].string, title: title, podcast: reference(byline), byline: byline,
            length: nil, thumbnail: row["thumbnail"], about: nil
        )
    }

    private static func episode(
        id: String?, title: JSONNode, podcast: PodcastRef?, byline: [MusicParser.Run], length: String?, thumbnail: JSONNode, about: String?
    ) -> PodcastEpisode? {
        guard let id, let title = MusicParser.text(title) else { return nil }
        let podcast = podcast ?? PodcastRef(title: "Podcast")
        let track = Track(
            id: id, title: title, artists: [ArtistRef(name: podcast.title)], duration: length.flatMap(duration),
            artworkURL: MusicParser.artworkURL(thumbnail), isVideo: true, podcast: podcast
        )
        // "1.2M views • 4d ago" on a page, "May 11, 2025 • Show" in search.
        let words = byline.filter { $0.browseID == nil }.map { $0.text.trimmingCharacters(in: separators) }.filter { !$0.isEmpty }
        return PodcastEpisode(track: track, published: words.last, about: about)
    }

    private static func reference(_ runs: [MusicParser.Run]) -> PodcastRef? {
        runs.first { $0.browseID.map(isShow) ?? false }.map { PodcastRef(id: $0.browseID, title: $0.text) }
    }

    private static func columns(of row: JSONNode) -> [JSONNode] {
        row["flexColumns"].array.map { $0["musicResponsiveListItemFlexColumnRenderer", "text"] }
    }

    private static let separators = CharacterSet(charactersIn: "•").union(.whitespaces)

    /// "2 hr 33 min", "27 min", "45 sec" or "1:02:03", in the device's language, so only the unit's first letter is looked at.
    static func duration(_ text: String) -> TimeInterval? {
        let text = text.trimmingCharacters(in: separators)
        if let clock = MusicParser.duration(text) { return clock }
        let numbers = text.split { !$0.isNumber }.compactMap { Double($0) }
        guard let first = numbers.first, first > 0 else { return nil }
        if numbers.count == 2 { return first * 3_600 + numbers[1] * 60 }
        let unit = text.lowercased().drop { !$0.isLetter }
        return numbers.count > 2 ? nil : first * (unit.hasPrefix("h") || unit.hasPrefix("st") ? 3_600 : unit.hasPrefix("s") ? 1 : 60)
    }
}
