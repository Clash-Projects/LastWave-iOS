import SwiftUI

/// The page of an album or playlist: cover, Play, songs, total time.
struct SongCollectionView: View {
    /// What the page was opened with; shown until the full page has loaded.
    let item: CatalogItem

    private struct Page: Sendable {
        var item: CatalogItem
        var tracks: [Track]
        var about: String?
    }

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var page: Page?

    private var shown: CatalogItem { page?.item ?? item }
    private var tracks: [Track] { page?.tracks ?? [] }

    private var artists: [ArtistRef] {
        if case .album(let album) = shown { album.artists } else { [] }
    }

    private var isAlbum: Bool { if case .album = item { true } else { false } }

    var body: some View {
        CoverPage(artworkURL: shown.artworkURL, title: shown.title) { gap in
            List {
                header
                    .padding(.top, gap)
                    .padding(.bottom, Metrics.gridGap)
                    .bareListRow()
                if page == nil {
                    loader.bareListRow()
                } else if tracks.isEmpty {
                    ContentUnavailableView("No Songs", systemImage: "music.note.list").bareListRow()
                } else {
                    songs
                    if let length = SongTotals.length(of: tracks) {
                        Text(length)
                            .font(.footnote)
                            .foregroundStyle(Color.waveSecondary)
                            .padding(.top, 12)
                            .padding(.bottom, Metrics.gridGap)
                            .bareListRow()
                    }
                }
            }
            .listStyle(.plain)
            .listRowSpacing(0)
            .environment(\.defaultMinListRowHeight, 0)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                SaveButton(item: shown) { $0(tracks) }.disabled(tracks.isEmpty && !isAlbum)
                Menu("More", systemImage: "ellipsis") { moreMenu }
            }
        }
    }

    private var loader: some View {
        let catalog = services.catalog
        let item = self.item
        return LoadingView {
            switch item {
            case .album(let album):
                var detail = try await catalog.album(id: album.id)
                // Keeps the picture already on screen instead of fetching it again at another size.
                detail.summary.artworkURL = album.artworkURL ?? detail.summary.artworkURL
                return Page(item: .album(detail.summary), tracks: detail.tracks, about: detail.description)
            case .playlist(let playlist):
                var detail = try await catalog.playlist(id: playlist.id)
                detail.summary.artworkURL = playlist.artworkURL ?? detail.summary.artworkURL
                return Page(item: .playlist(detail.summary), tracks: detail.tracks, about: detail.description)
            case .track, .artist:
                return Page(item: item, tracks: try await catalog.tracks(of: item))
            }
        } content: { loaded in
            Color.clear.onAppear { page = loaded }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.cardArtwork)
    }

    private var songs: some View {
        ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
            TrackRow(track: track, leading: isAlbum ? .number(index + 1) : .artwork) {
                services.player.play(tracks, startingAt: index)
            }
            // TrackRow leading padding (12) + number (28) or artwork (48) + gap (12).
            .hairlineBelow(inset: isAlbum ? 52 : 72, isVisible: index < tracks.count - 1)
            .bareListRow()
            .queueSwipe(track, player: services.player, playNextOnSwipe: services.settings.playNextOnSwipe)
        }
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        if sizeClass == .regular {
            HStack(spacing: Metrics.sectionGap) {
                Artwork(url: shown.artworkURL, side: Metrics.detailArtwork)
                details
            }
        } else {
            details
        }
    }

    private var details: some View {
        // Apple's album header centres on a phone and leads on wider screens,
        // where the artwork sits beside it.
        let isCentred = sizeClass != .regular
        return VStack(alignment: isCentred ? .center : .leading, spacing: Metrics.gridGap) {
            VStack(alignment: isCentred ? .center : .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(shown.title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                    if shown.isExplicit { ExplicitBadge() }
                }
                .multilineTextAlignment(isCentred ? .center : .leading)
                if !artists.isEmpty {
                    artistButton
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.waveAccent)
                }
                Text(meta).font(.footnote).foregroundStyle(Color.waveSecondary)
            }
            PlayBar(tracks: tracks)
            if let text = page?.about {
                ExpandableText(text: text).font(.footnote).foregroundStyle(Color.waveSecondary)
            }
            EditorialHairline()
        }
        .frame(maxWidth: .infinity, alignment: isCentred ? .center : .leading)
    }

    @ViewBuilder
    private var artistButton: some View {
        let linked = artists.filter { $0.id != nil }
        let label = Text(artists.line).padding(.vertical, 10).contentShape(.rect).padding(.vertical, -10)
        if linked.isEmpty {
            Text(artists.line)
        } else if linked.count == 1 {
            Button { open(linked[0]) } label: { label }.buttonStyle(.plain)
        } else {
            Menu { artistMenu(linked) } label: { label }.buttonStyle(.plain)
        }
    }

    private func artistMenu(_ linked: [ArtistRef]) -> some View {
        ForEach(linked, id: \.self) { artist in
            Button(artist.name, systemImage: "music.mic") { open(artist) }
        }
    }

    private func open(_ artist: ArtistRef) {
        guard let id = artist.id else { return }
        navigator.open(.artist(ArtistSummary(id: id, name: artist.name)))
    }

    /// For example "Album · 2026 · 12 songs".
    private var meta: String {
        var parts = [shown.labelledCaption]
        if case .album(let album) = shown { parts = ["Album"] + [album.year].compactMap(\.self) }
        // The catalogue's playlist lines often hold the count already.
        if !tracks.isEmpty, !parts[0].localizedCaseInsensitiveContains("song") { parts.append(SongTotals.count(tracks.count)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var moreMenu: some View {
        Section {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { services.player.playNext(tracks) }
            Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { services.player.append(tracks) }
            Button("Add to Playlist…", systemImage: "text.badge.plus") { navigator.playlistPicker = .init(tracks: tracks) }
        }
        .disabled(tracks.isEmpty)
        Section {
            artistMenu(artists.filter { $0.id != nil })
            if let link = shown.link { ShareLink(item: link) }
        }
    }
}

/// Downloads what is missing, stops what is running, or removes what is there.
struct DownloadButton: View {
    let tracks: [Track]

    @Environment(AppServices.self) private var services
    @State private var isConfirming = false

    var body: some View {
        let downloads = services.downloads
        let states = Dictionary(downloads.items.map { ($0.id, $0.state) }) { first, _ in first }
        Group {
            switch DownloadProgress(of: tracks.map { states[$0.id] }) {
            case .incomplete:
                Button("Download", systemImage: "arrow.down") { downloads.download(tracks) }
            case .running:
                Button("Stop Downloading", systemImage: "stop.fill") {
                    for track in tracks where !DownloadProgress.isDone(states[track.id]) { downloads.remove(track.id) }
                }
            case .done:
                Button("Remove Downloads", systemImage: "checkmark") { isConfirming = true }
            }
        }
        .confirmationDialog("Remove Downloads?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { for track in tracks { downloads.remove(track.id) } }
        }
    }
}

/// Where a whole album or playlist stands.
enum DownloadProgress {
    /// Something is still to be asked for, or has failed.
    case incomplete
    case running, done

    init(of states: [DownloadItem.State?]) {
        if states.isEmpty || states.contains(where: { state in
            if case .failed = state { true } else { state == nil }
        }) {
            self = .incomplete
        } else {
            self = states.allSatisfy(Self.isDone) ? .done : .running
        }
    }

    static func isDone(_ state: DownloadItem.State?) -> Bool {
        if case .done = state { true } else { false }
    }
}

enum SongTotals {
    static func count(_ count: Int) -> String { count == 1 ? "1 song" : "\(count.formatted()) songs" }

    /// For example "1 hour, 12 minutes"; nil when no length is known.
    static func length(of tracks: [Track]) -> String? {
        let seconds = tracks.reduce(0) { $0 + ($1.duration ?? 0) }
        guard seconds > 0 else { return nil }
        return Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }
}
