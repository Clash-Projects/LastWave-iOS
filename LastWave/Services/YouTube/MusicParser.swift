import Foundation

/// Turns YouTube Music's renderers into catalogue models. Anything unknown is skipped.
enum MusicParser {
    struct Run {
        var text: String
        var browseID: String?

        init(_ node: JSONNode) {
            text = node["text"].string ?? ""
            browseID = node["navigationEndpoint", "browseEndpoint", "browseId"].string
        }

        var isArtist: Bool { browseID?.hasPrefix("UC") ?? false }
        var isAlbum: Bool { browseID?.hasPrefix("MPRE") ?? false }
    }

    static func runs(_ text: JSONNode) -> [Run] { text["runs"].array.map(Run.init) }

    static func text(_ node: JSONNode?) -> String? {
        guard let node else { return nil }
        let joined = runs(node).map(\.text).joined()
        let value = (joined.isEmpty ? node["simpleText"].string ?? "" : joined).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    // MARK: Items

    /// `labelled`: the byline starts with a word for the kind, such as "Song", as in unfiltered search.
    static func item(_ element: JSONNode, labelled: Bool = false) -> CatalogItem? {
        let row = element["musicResponsiveListItemRenderer"]
        if row.exists { return listItem(row, labelled: labelled) }
        let card = element["musicTwoRowItemRenderer"]
        if card.exists { return cardItem(card) }
        return nil
    }

    static func tracks(_ elements: [JSONNode]) -> [Track] {
        unique(elements.compactMap { element -> Track? in
            guard case .track(let track)? = item(element) else { return nil }
            return track
        })
    }

    /// `row` is the content of a list row.
    static func song(_ row: JSONNode) -> Track? {
        guard case .track(let track)? = listItem(row, labelled: false) else { return nil }
        return track
    }

    private static func listItem(_ row: JSONNode, labelled: Bool) -> CatalogItem? {
        let columns = row["flexColumns"].array.map { $0["musicResponsiveListItemFlexColumnRenderer", "text"] }
        guard let titleColumn = columns.first, let title = text(titleColumn) else { return nil }
        let isExplicit = hasExplicitBadge(row["badges"])
        let byline = columns.dropFirst().first.map(runs) ?? []

        let browse = row["navigationEndpoint", "browseEndpoint"]
        if browse.exists {
            return entity(browse, title: title, byline: byline, labelled: labelled, thumbnail: row["thumbnail"], isExplicit: isExplicit)
        }

        let watches: [JSONNode] = (titleColumn["runs"].array.first.map { [$0["navigationEndpoint", "watchEndpoint"]] } ?? []) + [
            row["navigationEndpoint", "watchEndpoint"],
            row["overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint", "watchEndpoint"],
        ]
        guard let id = row["playlistItemData", "videoId"].string ?? watches.compactMap({ $0["videoId"].string }).first else { return nil }
        let details = columns.dropFirst().flatMap(runs)
        let fixed = row["fixedColumns"].array.flatMap { runs($0["musicResponsiveListItemFixedColumnRenderer", "text"]) }
        return track(
            id: id, title: title, byline: byline, details: details + fixed, labelled: labelled,
            type: watches.compactMap(videoType).first, thumbnail: row["thumbnail"], isExplicit: isExplicit
        ).map(CatalogItem.track)
    }

    private static func cardItem(_ card: JSONNode) -> CatalogItem? {
        guard let title = text(card["title"]) else { return nil }
        let byline = runs(card["subtitle"])
        let isExplicit = hasExplicitBadge(card["subtitleBadges"])
        let watch = card["navigationEndpoint", "watchEndpoint"]
        if let id = watch["videoId"].string {
            return track(
                id: id, title: title, byline: byline, details: byline, labelled: segments(byline).count > 2,
                type: videoType(watch), thumbnail: card["thumbnailRenderer"], isExplicit: isExplicit
            ).map(CatalogItem.track)
        }
        return entity(
            card["navigationEndpoint", "browseEndpoint"], title: title, byline: byline, labelled: true,
            thumbnail: card["thumbnailRenderer"], isExplicit: isExplicit
        )
    }

    /// The large card above unfiltered search results.
    static func topResult(_ card: JSONNode) -> CatalogItem? {
        guard let title = text(card["title"]) else { return nil }
        let byline = runs(card["subtitle"])
        let endpoint = card["title", "runs"].array.first?["navigationEndpoint"] ?? card["onTap"]
        let watch = endpoint["watchEndpoint"]
        let isExplicit = hasExplicitBadge(card["subtitleBadges"])
        if let id = watch["videoId"].string {
            return track(
                id: id, title: title, byline: byline, details: byline, labelled: true,
                type: videoType(watch), thumbnail: card["thumbnail"], isExplicit: isExplicit
            ).map(CatalogItem.track)
        }
        return entity(endpoint["browseEndpoint"], title: title, byline: byline, labelled: true, thumbnail: card["thumbnail"], isExplicit: isExplicit)
    }

    /// A song in a radio or mix queue.
    static func queueTrack(_ element: JSONNode) -> Track? {
        let wrapped = element["playlistPanelVideoWrapperRenderer", "primaryRenderer", "playlistPanelVideoRenderer"]
        let row = wrapped.exists ? wrapped : element["playlistPanelVideoRenderer"]
        let watch = row["navigationEndpoint", "watchEndpoint"]
        guard !row["unplayableText"].exists, let title = text(row["title"]),
              let id = row["videoId"].string ?? watch["videoId"].string else { return nil }
        let byline = runs(row["longBylineText"])
        return track(
            id: id, title: title, byline: byline, details: byline + runs(row["lengthText"]), labelled: false,
            type: videoType(watch), thumbnail: row["thumbnail"], isExplicit: hasExplicitBadge(row["badges"])
        )
    }

    private static func entity(
        _ browse: JSONNode, title: String, byline: [Run], labelled: Bool, thumbnail: JSONNode, isExplicit: Bool
    ) -> CatalogItem? {
        guard let id = browse["browseId"].string else { return nil }
        let page = browse["browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig", "pageType"].string
        let subtitle = byline.map(\.text).joined()
        let artwork = artworkURL(thumbnail)
        switch page {
        case "MUSIC_PAGE_TYPE_ALBUM":
            return .album(AlbumSummary(
                id: id, title: title, artists: artists(byline, labelled: labelled), year: year(in: byline),
                artworkURL: artwork, isExplicit: isExplicit
            ))
        case "MUSIC_PAGE_TYPE_ARTIST":
            // "Artist • 72M monthly audience" in search, only the audience elsewhere.
            return .artist(ArtistSummary(id: id, name: title, subtitle: segments(byline).last, artworkURL: artwork))
        case "MUSIC_PAGE_TYPE_PLAYLIST":
            let id = id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
            return .playlist(PlaylistSummary(id: id, title: title, subtitle: subtitle.isEmpty ? nil : subtitle, artworkURL: artwork))
        default:
            return nil
        }
    }

    private static func track(
        id: String, title: String, byline: [Run], details: [Run], labelled: Bool,
        type: String?, thumbnail: JSONNode, isExplicit: Bool
    ) -> Track? {
        guard type != "MUSIC_VIDEO_TYPE_PODCAST_EPISODE" else { return nil }
        let isVideo = type != nil && type != "MUSIC_VIDEO_TYPE_ATV"
        return Track(
            id: id,
            title: title,
            artists: artists(byline, labelled: labelled),
            album: details.first(where: \.isAlbum).map { AlbumRef(id: $0.browseID, title: $0.text) },
            duration: details.lazy.compactMap { duration($0.text) }.first,
            artworkURL: isVideo ? videoArtworkURL(id, thumbnail) : artworkURL(thumbnail),
            isExplicit: isExplicit,
            isVideo: isVideo
        )
    }

    private static func videoType(_ watch: JSONNode) -> String? {
        watch["watchEndpointMusicSupportedConfigs", "watchEndpointMusicConfig", "musicVideoType"].string
    }

    static func hasExplicitBadge(_ badges: JSONNode) -> Bool {
        badges.array.contains { $0["musicInlineBadgeRenderer", "icon", "iconType"].string == "MUSIC_EXPLICIT_BADGE" }
    }

    // MARK: Bylines

    /// Linked artists, or the first part that reads like a name when nothing is linked.
    static func artists(_ byline: [Run], labelled: Bool) -> [ArtistRef] {
        let linked = byline.filter(\.isArtist).map { ArtistRef(id: $0.browseID, name: $0.text) }
        guard linked.isEmpty else { return linked }
        let names = segments(byline.filter { !$0.isAlbum }).dropFirst(labelled ? 1 : 0)
        return names.first { duration($0) == nil && !isYear($0) && !isCount($0) }.map { [ArtistRef(name: $0)] } ?? []
    }

    /// The parts of "A • B • C".
    private static func segments(_ runs: [Run]) -> [String] {
        runs.map(\.text).joined()
            .components(separatedBy: " • ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func year(in runs: [Run]) -> String? { segments(runs).first(where: isYear) }

    private static func isYear(_ text: String) -> Bool { text.count == 4 && text.allSatisfy(\.isNumber) }

    /// "1.2B plays" and the like. English only; other languages rarely reach it, since real artists are linked.
    private static func isCount(_ text: String) -> Bool {
        text.first?.isNumber == true
            && ["play", "view", "listen", "subscrib", "monthly", "song", "track"].contains { text.localizedCaseInsensitiveContains(" \($0)") }
    }

    static func duration(_ text: String) -> TimeInterval? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0
        for part in parts {
            guard let part, part >= 0 else { return nil }
            total = total * 60 + part
        }
        return TimeInterval(total)
    }

    // MARK: Artwork

    static func artworkURL(_ thumbnail: JSONNode, side: Int = 544) -> URL? {
        guard let address = largest(thumbnail)?["url"].string else { return nil }
        return URL(string: resized(address, side: side))
    }

    /// Covers are never cropped, so a square cut from a video gives way to the whole 16:9 frame.
    private static func videoArtworkURL(_ id: String, _ thumbnail: JSONNode) -> URL? {
        if let image = largest(thumbnail), let address = image["url"].string,
           let width = image["width"].int, let height = image["height"].int, width > height { return URL(string: address) }
        // Smaller than hq720, but the only wide frame that every video has.
        return URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")
    }

    private static func largest(_ thumbnail: JSONNode) -> JSONNode? {
        thumbnail.all("thumbnails").first { !$0.array.isEmpty }?.array.last
    }

    private static func resized(_ address: String, side: Int) -> String {
        let address = address.hasPrefix("//") ? "https:\(address)" : address
        guard address.contains("googleusercontent.com") || address.contains("ggpht.com"),
              let options = address.lastIndex(of: "=") else { return address }
        // "-p" centres artist photos on the face, for round avatars.
        let isPortrait = address[options...].contains("-p-")
        return "\(address[..<options])=w\(side)-h\(side)\(isPortrait ? "-p" : "")-l90-rj"
    }

    // MARK: Lists

    static func shelf(_ carousel: JSONNode) -> Shelf? {
        let header = carousel["header", "musicCarouselShelfBasicHeaderRenderer"]
        let elements = carousel["contents"].array
        let items = unique(elements.compactMap { item($0) })
        guard let title = text(header["title"]), let first = items.first else { return nil }
        return Shelf(
            id: "\(title)|\(first.id)", title: title, subtitle: text(header["strapline"]),
            style: elements.allSatisfy { $0["musicResponsiveListItemRenderer"].exists } ? .songs : .cards,
            items: items
        )
    }

    /// The token at the end of a list, in either of the two forms in use.
    static func continuation(_ list: JSONNode, rows: [JSONNode]) -> String? {
        rows.last?["continuationItemRenderer"].all("continuationCommand").lazy.compactMap { $0["token"].string }.first
            ?? list["continuations"].array.lazy.compactMap { $0["nextContinuationData", "continuation"].string }.first
    }

    /// Keeps the first of each ID, which lists on screen need.
    static func unique<Item: Identifiable>(_ items: [Item]) -> [Item] {
        var seen = Set<Item.ID>()
        return items.filter { seen.insert($0.id).inserted }
    }

    static func uniqueValues<Value: Hashable>(_ values: [Value]) -> [Value] {
        var seen = Set<Value>()
        return values.filter { seen.insert($0).inserted }
    }
}
