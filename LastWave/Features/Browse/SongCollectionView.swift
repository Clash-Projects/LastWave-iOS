import SwiftUI

/// The page of an album or playlist: artwork, Play and Shuffle, songs, totals.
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
    @State private var isTitleInBar = false

    private var shown: CatalogItem { page?.item ?? item }
    private var tracks: [Track] { page?.tracks ?? [] }

    private var artists: [ArtistRef] {
        if case .album(let album) = shown { album.artists } else { [] }
    }

    private var isAlbum: Bool { if case .album = item { true } else { false } }

    var body: some View {
        List {
            header
                .padding(.bottom, Metrics.gridGap)
                .listRowInsets(EdgeInsets(top: 8, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if page == nil {
                loader.listRowSeparator(.hidden)
            } else if tracks.isEmpty {
                ContentUnavailableView("No Songs", systemImage: "music.note.list").listRowSeparator(.hidden)
            } else {
                songs
                Text(SongTotals.text(for: tracks))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, Metrics.gridGap)
                    .listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
                    .listRowSeparator(.hidden, edges: .bottom)
            }
        }
        .listStyle(.plain)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            // By then the artwork and the title under it are behind the bar.
            geometry.contentOffset.y + geometry.contentInsets.top > Metrics.detailArtwork + 48
        } action: { _, isPast in
            isTitleInBar = isPast
        }
        .collapsingTitle(shown.title, isInBar: isTitleInBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                SaveButton(item: shown) { $0(tracks) }.disabled(tracks.isEmpty && !isAlbum)
                DownloadButton(tracks: tracks)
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
            .listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
            .alignmentGuide(.listRowSeparatorLeading) { [isAlbum] _ in isAlbum ? 40 : Metrics.rowArtwork + 12 }
            .queueSwipe(track, player: services.player)
        }
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        if sizeClass == .regular {
            HStack(spacing: Metrics.sectionGap) {
                artwork
                VStack(alignment: .leading, spacing: Metrics.gridGap) {
                    titles(alignment: .leading)
                    CollectionPlayButtons(tracks: tracks).frame(maxWidth: 360)
                    about
                }
                Spacer(minLength: 0)
            }
        } else {
            VStack(spacing: Metrics.gridGap) {
                artwork
                titles(alignment: .center)
                CollectionPlayButtons(tracks: tracks)
                about
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var artwork: some View {
        Artwork(url: shown.artworkURL, side: Metrics.detailArtwork)
            .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    private func titles(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(shown.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if shown.isExplicit { ExplicitBadge() }
            }
            if !artists.isEmpty { artistButton.font(.title3) }
            Text(meta).font(.footnote).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(alignment == .center ? .center : .leading)
    }

    @ViewBuilder
    private var artistButton: some View {
        let linked = artists.filter { $0.id != nil }
        let label = Text(artists.line).padding(.vertical, 10).contentShape(.rect).padding(.vertical, -10)
        if linked.isEmpty {
            Text(artists.line).foregroundStyle(.secondary)
        } else if linked.count == 1 {
            Button { open(linked[0]) } label: { label }.buttonStyle(.borderless)
        } else {
            Menu { artistMenu(linked) } label: { label }.buttonStyle(.borderless)
        }
    }

    private func artistMenu(_ linked: [ArtistRef]) -> some View {
        ForEach(linked, id: \.self) { artist in
            Button(artist.name, systemImage: "music.microphone") { open(artist) }
        }
    }

    private func open(_ artist: ArtistRef) {
        guard let id = artist.id else { return }
        navigator.open(.artist(ArtistSummary(id: id, name: artist.name)))
    }

    private var meta: String {
        if case .album(let album) = shown { return ["Album", album.year].compactMap(\.self).joined(separator: " · ") }
        return shown.labelledCaption
    }

    @ViewBuilder
    private var about: some View {
        if let text = page?.about {
            ExpandableText(text: text).font(.footnote).foregroundStyle(.secondary)
        }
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

/// Play and Shuffle side by side.
private struct CollectionPlayButtons: View {
    let tracks: [Track]

    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .headline) private var scaledHeight: CGFloat = 48
    @State private var starts = 0

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Metrics.gridGap))
            : AnyLayout(HStackLayout(spacing: Metrics.gridGap))
        layout {
            Button { start(shuffled: false) } label: { label("Play", "play.fill").foregroundStyle(Color(.systemBackground)) }
                .prominentAction()
                .frame(height: max(48, scaledHeight))
            Button { start(shuffled: true) } label: { label("Shuffle", "shuffle") }
                .secondaryAction()
                .frame(height: max(48, scaledHeight))
        }
        .buttonBorderShape(.capsule)
        .disabled(tracks.isEmpty)
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
    }

    private func start(shuffled: Bool) {
        services.player.play(tracks, shuffled: shuffled)
        starts += 1
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.headline)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                Button("Download", systemImage: "arrow.down.circle") { downloads.download(tracks) }
            case .running:
                Button("Stop Downloading", systemImage: "stop.circle") {
                    for track in tracks where !DownloadProgress.isDone(states[track.id]) { downloads.remove(track.id) }
                }
            case .done:
                Button("Remove Downloads", systemImage: "arrow.down.circle.fill") { isConfirming = true }
            }
        }
        .disabled(tracks.isEmpty)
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
    /// For example "12 songs, 48 minutes".
    static func text(for tracks: [Track]) -> String {
        let count = tracks.count == 1 ? "1 song" : "\(tracks.count.formatted()) songs"
        let seconds = tracks.reduce(0) { $0 + ($1.duration ?? 0) }
        guard seconds > 0 else { return count }
        let length = Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        return "\(count), \(length)"
    }
}

/// Three lines that open on a tap.
struct ExpandableText: View {
    let text: String
    @State private var isExpanded = false

    var body: some View {
        Button { withAnimation(.snappy) { isExpanded.toggle() } } label: {
            Text(text)
                .lineLimit(isExpanded ? nil : 3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// An inline title that stays out of the bar while the page header still shows it.
    func collapsingTitle(_ title: String, isInBar: Bool) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .opacity(isInBar ? 1 : 0)
                        .animation(.smooth(duration: 0.2), value: isInBar)
                        .accessibilityHidden(!isInBar)
                }
            }
    }
}
