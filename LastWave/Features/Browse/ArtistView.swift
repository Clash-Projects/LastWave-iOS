import SwiftUI

struct ArtistView: View {
    let summary: ArtistSummary

    private static let headerHeight: CGFloat = 340

    @Environment(AppServices.self) private var services
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var detail: ArtistDetail?
    @State private var isCollapsed = false
    @State private var showsAllSongs = false

    private var shown: ArtistSummary { detail?.summary ?? summary }
    private var songs: [Track] { detail?.topTracks ?? [] }

    var body: some View {
        GeometryReader { proxy in
            let barHeight = proxy.safeAreaInsets.top
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Metrics.sectionGap) {
                    header(width: proxy.size.width, barHeight: barHeight)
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
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: Bool.self) { [limit = Self.headerHeight - barHeight - 32] geometry in
                geometry.contentOffset.y > limit
            } action: { _, isPast in
                isCollapsed = isPast
            }
        }
        .collapsingTitle(shown.name, isInBar: isCollapsed)
        .barOverPicture(isCollapsed: isCollapsed)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                SaveButton(item: .artist(shown)) { $0(songs) }
                Menu("More", systemImage: "ellipsis") {
                    Button("Shuffle", systemImage: "shuffle") { services.player.play(songs, shuffled: true) }.disabled(songs.isEmpty)
                    if let link = CatalogItem.artist(shown).link { ShareLink(item: link) }
                }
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

    // MARK: Header

    private func header(width: CGFloat, barHeight: CGFloat) -> some View {
        picture(width: width)
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: barHeight + 24)
            }
            .visualEffect { [height = Self.headerHeight] content, proxy in
                // Pulling down stretches the picture instead of opening a gap above it.
                let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
                return content.scaleEffect(1 + pull / height, anchor: .bottom)
            }
            .overlay(alignment: .bottom) { nameBlock }
    }

    @ViewBuilder
    private func picture(width: CGFloat) -> some View {
        // Until the page is loaded only a small picture is known; swapping it would flash.
        let url = detail?.summary.artworkURL ?? (detail == nil ? nil : summary.artworkURL)
        if sizeClass == .regular {
            Artwork(url: url, side: Metrics.detailArtwork)
                .blur(radius: 24)
                .scaleEffect(width / Metrics.detailArtwork * 1.3)
                .frame(width: width, height: Self.headerHeight)
                .clipped()
        } else {
            // A little wider than the screen, so the rounded corners of the artwork stay outside. The end that does not fit is under the scrim.
            Artwork(url: url, side: width + 16)
                .offset(y: -8)
                .frame(width: width, height: Self.headerHeight, alignment: .top)
                .clipped()
        }
    }

    private var nameBlock: some View {
        HStack(alignment: .bottom, spacing: Metrics.gridGap) {
            if sizeClass == .regular {
                Artwork(url: detail?.summary.artworkURL ?? summary.artworkURL, side: Metrics.cardArtwork, isCircle: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(shown.name)
                    .font(.largeTitle.bold())
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = shown.subtitle { Text(subtitle).font(.subheadline) }
            }
            .foregroundStyle(.white)
            Spacer(minLength: 0)
            Button { services.player.play(songs, shuffled: false) } label: {
                Image(systemName: "play.fill")
                    .font(.title2)
                    .foregroundStyle(Color(.systemBackground))
                    .frame(width: 36, height: 36)
            }
            .prominentAction()
            .buttonBorderShape(.circle)
            .disabled(songs.isEmpty)
            .accessibilityLabel("Play")
        }
        .padding(.top, 64)
        .padding([.horizontal, .bottom], Metrics.margin)
        // Dark enough behind the whole name for white text on a white picture, however many lines it takes.
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).frame(height: 64)
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    // MARK: Content

    private var topSongs: some View {
        // shortcut: opens in place, until there is a route for a plain list of songs.
        let visible = showsAllSongs ? songs : Array(songs.prefix(5))
        let toggle = (title: showsAllSongs ? "Show Less" : "See All", action: { withAnimation(.snappy) { showsAllSongs.toggle() } })
        return VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: "Top Songs", button: songs.count > 5 ? toggle : nil)
            LazyVStack(spacing: 0) {
                ForEach(Array(visible.enumerated()), id: \.offset) { index, track in
                    if index > 0 { Divider().padding(.leading, Metrics.rowArtwork + 12) }
                    TrackRow(track: track) { services.player.play(songs, startingAt: index) }
                }
            }
        }
        .padding(.horizontal, Metrics.margin)
    }

    private func about(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: "About")
            ExpandableText(text: text)
        }
        .padding(.horizontal, Metrics.margin)
    }
}

private extension View {
    /// Clears the bar while the picture is under it, and keeps the status bar white there.
    @ViewBuilder
    func barOverPicture(isCollapsed: Bool) -> some View {
        let dark = toolbarColorScheme(isCollapsed ? nil : .dark, for: .navigationBar)
        if #available(iOS 26, *) {
            dark.scrollEdgeEffectHidden(!isCollapsed, for: .top)
        } else {
            dark.toolbarBackgroundVisibility(isCollapsed ? .visible : .hidden, for: .navigationBar)
        }
    }
}
