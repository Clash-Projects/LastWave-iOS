import SwiftUI

struct ArtistView: View {
    let summary: ArtistSummary

    @Environment(AppServices.self) private var services
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var detail: ArtistDetail?
    @State private var showsAllSongs = false

    private var shown: ArtistSummary { detail?.summary ?? summary }
    private var songs: [Track] { detail?.topTracks ?? [] }

    var body: some View {
        CoverPage(artworkURL: shown.artworkURL ?? summary.artworkURL, title: shown.name) { gap in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    header.padding(.top, gap)
                    if let detail {
                        if !songs.isEmpty { topSongs }
                        ForEach(detail.shelves) { ShelfView(shelf: $0, pageArtist: summary.id) }
                        if let text = detail.description { about(text) }
                    } else {
                        loader
                    }
                }
                .padding(.bottom, Metrics.sectionGap)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                SaveButton(item: .artist(shown)) { $0(songs) }
                if let link = CatalogItem.artist(shown).link { ShareLink(item: link) }
            }
        }
    }

    private var loader: some View {
        let catalog = services.catalog
        let id = summary.id
        return LoadingView {
            try await catalog.artist(id: id)
        } content: { loaded in
            Color.clear.onAppear { detail = loaded }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.cardArtwork)
    }

    private var header: some View {
        HStack(spacing: Metrics.sectionGap) {
            if sizeClass == .regular {
                Artwork(url: shown.artworkURL ?? summary.artworkURL, side: Metrics.detailArtwork, isCircle: true)
            }
            VStack(alignment: .leading, spacing: Metrics.gridGap) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(shown.name).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text(shown.subtitle ?? "Artist").font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                PlayBar(tracks: songs, canDownload: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Metrics.margin)
    }

    private var topSongs: some View {
        // shortcut: opens in place, until there is a route for a plain list of songs.
        let visible = showsAllSongs ? songs : Array(songs.prefix(5))
        let toggle = (title: showsAllSongs ? "Show Less" : "See All", action: { withAnimation(.snappy) { showsAllSongs.toggle() } })
        return VStack(alignment: .leading, spacing: 6) {
            ShelfHeader(title: "Top Songs", button: songs.count > 5 ? toggle : nil)
            LazyVStack(spacing: 0) {
                ForEach(Array(visible.enumerated()), id: \.offset) { index, track in
                    // TrackRow leading padding (12) + artwork (48) + gap (12).
                    TrackRow(track: track) { services.player.play(songs, startingAt: index) }
                        .hairlineBelow(inset: 72, isVisible: index < visible.count - 1)
                }
            }
        }
        .padding(.horizontal, Metrics.margin)
    }

    private func about(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ShelfHeader(title: "About")
            ExpandableText(text: text)
                .font(.subheadline)
                .foregroundStyle(Color.waveSecondary)
        }
        .padding(.horizontal, Metrics.margin)
    }
}
