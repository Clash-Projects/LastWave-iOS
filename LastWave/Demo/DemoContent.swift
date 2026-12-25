import Foundation

/// Made-up songs for previews and CI screenshots. `demo://` artwork is drawn by the artwork view.
enum DemoContent {
    private static let names: [(title: String, artist: String, album: String, length: TimeInterval)] = [
        ("Paper Lanterns", "Mira Vale", "Slow Harbour", 214),
        ("Night Bus to Anywhere", "The Low Tides", "Last Stop", 187),
        ("Glass Garden", "Oren & Sol", "Glass Garden", 243),
        ("Saltwater Radio", "Mira Vale", "Slow Harbour", 201),
        ("Every Window in the City Is Still Awake Tonight", "Juniper Static", "Afterglow Hotel", 266),
        ("Citrus", "Kaya Bloom", "Citrus", 158),
        ("Half a Moon", "The Low Tides", "Last Stop", 229),
        ("Velvet Static", "Juniper Static", "Afterglow Hotel", 195),
        ("Morning Without Maps", "Oren & Sol", "Glass Garden", 252),
        ("Ferris", "Kaya Bloom", "Citrus", 176),
        ("Quiet Machines", "Theo Marsh", "Quiet Machines", 301),
        ("Rooftop Weather", "Theo Marsh", "Quiet Machines", 219),
    ]

    private static func slug(_ text: String) -> String {
        text.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
    }

    private static func artwork(_ seed: String) -> URL? { URL(string: "demo://artwork/\(slug(seed))") }

    static let tracks: [Track] = names.enumerated().map { index, item in
        Track(
            id: "demo-\(index)",
            title: item.title,
            artists: [ArtistRef(id: slug(item.artist), name: item.artist)],
            album: AlbumRef(id: slug(item.album), title: item.album),
            duration: item.length,
            artworkURL: artwork(item.album),
            isExplicit: index % 5 == 1
        )
    }

    static let albums: [AlbumSummary] = {
        var seen = Set<String>()
        return tracks.compactMap { track in
            guard let album = track.album, let id = album.id, seen.insert(id).inserted else { return nil }
            return AlbumSummary(id: id, title: album.title, artists: track.artists, year: "2026", artworkURL: track.artworkURL)
        }
    }()

    static let artists: [ArtistSummary] = {
        var seen = Set<String>()
        return tracks.compactMap { track in
            guard let artist = track.artists.first, let id = artist.id, seen.insert(id).inserted else { return nil }
            return ArtistSummary(id: id, name: artist.name, subtitle: "Artist", artworkURL: artwork(artist.name))
        }
    }()

    static let playlists: [PlaylistSummary] = ["Soft Focus", "Late Drive", "Sunday Kitchen", "Deep Work"].map {
        PlaylistSummary(id: slug($0), title: $0, subtitle: "LastWave", artworkURL: artwork($0))
    }

    static let podcasts: [PodcastShow] = [("Second Side", "Theo Marsh"), ("Harbour Talk", "Mira Vale"), ("Loud Rooms", "Kaya Bloom")].map {
        PodcastShow(id: slug($0.0), title: $0.0, publisher: $0.1, artworkURL: artwork($0.0))
    }

    static let episodes: [PodcastEpisode] = ["The Tape Nobody Kept", "How a Chorus Finds Its Room", "Recording in the Rain", "Letters to a Drummer"]
        .enumerated().map { index, title in
            let show = podcasts[index % podcasts.count]
            return PodcastEpisode(
                track: Track(
                    id: "episode-\(index)", title: title, artists: [ArtistRef(name: show.title)], duration: Double(1_800 + index * 640),
                    artworkURL: show.artworkURL, podcast: PodcastRef(id: show.id, title: show.title)
                ),
                published: "\(index + 1)d ago", about: "What was left on the floor, and who went back for it."
            )
        }

    static let home = HomePage(shelves: [
        Shelf(id: "picks", title: "Quick Picks", subtitle: nil, style: .songs, items: tracks.map(CatalogItem.track)),
        Shelf(id: "albums", title: "Albums for You", subtitle: nil, style: .cards, items: albums.map(CatalogItem.album)),
        Shelf(id: "mixes", title: "Made for Tonight", subtitle: "Based on what you play", style: .cards, items: playlists.map(CatalogItem.playlist)),
        Shelf(id: "artists", title: "Artists You Love", subtitle: nil, style: .cards, items: artists.map(CatalogItem.artist)),
    ], continuation: nil)

    static func mix(isRunning: Bool) -> MixStatus {
        let notes = MixNotes(
            oldBPM: 120, newBPM: 124, oldKey: SongKey(tonic: 9, isMinor: true), newKey: SongKey(tonic: 4, isMinor: true), outcome: .matched(bars: 8)
        )
        let plan = MixPlan(cueOut: 190, cueIn: 0.5, length: 16, shape: .bassSwap, tempo: 120.0 / 124, bassSwap: (0.5, 0.5), notes: notes)
        return MixStatus(plan: plan, isAutomatic: true, old: tracks[1], new: tracks[0], start: .now, isRunning: isRunning)
    }

    static let lyrics: Lyrics = {
        let text = [
            "Paper lanterns over the water",
            "Every one of them a name",
            "You said the tide would bring them back here",
            "But the tide was not the same",
            "So I'll wait up on the harbour wall",
            "With a light in either hand",
            "Till the quiet carries all of it",
            "Slowly back to land",
        ]
        var clock: TimeInterval = 6
        let lines = text.enumerated().map { index, line in
            let pieces = line.split(separator: " ").map(String.init)
            let start = clock
            let step = 0.42
            let words = pieces.enumerated().map { offset, piece in
                LyricWord(text: piece, start: start + Double(offset) * step, end: start + Double(offset + 1) * step)
            }
            clock = start + Double(pieces.count) * step + 0.9
            return LyricLine(id: index, text: line, start: start, end: clock, words: words, role: index == 3 ? .duet : .lead)
        }
        return Lyrics(lines: lines, sync: .word, source: "LastWave Lyrics")
    }()
}
