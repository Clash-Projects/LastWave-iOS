import Observation
import SwiftUI

/// Surfaces coloured by a cover: dark versions of its colours under white text, light ones under near-black text.
struct CoverTint {
    /// Share of the cover still visible where the name starts.
    static let coverBehindName = 0.32

    var page = Color.waveBackground
    var card = Color.waveCard
    /// Three stops for a coloured card.
    var field = [Color.waveCard, .waveCard, .waveCard]

    init(palette: ArtworkPalette?, scheme: ColorScheme) {
        guard let colors = palette?.background(for: .dark), let main = colors.first else { return }
        if scheme == .dark {
            page = .waveBackground.mix(with: Color(main), by: 0.5)
            card = page.mix(with: .white, by: 0.08)
            field = colors.map { Color($0).mix(with: .black, by: 0.12) }
        } else {
            page = .white.mix(with: Color(main.vivid), by: 0.24)
            card = .white.mix(with: Color(main.vivid), by: 0.07)
            field = zip(colors, [0.3, 0.26, 0.22]).map { Color.white.mix(with: Color($0.vivid), by: $1) }
        }
    }
}

private extension Color.Resolved {
    /// As bright as its hue allows: the palette is darkened for white text and would turn white into grey.
    var vivid: Self { scaled(by: 1 / max(linearRed, linearGreen, linearBlue, 0.02)) }
}

/// Loads a cover's colours and hands them to its content.
struct CoverColors<Content: View>: View {
    let url: URL?
    @ViewBuilder let content: (CoverTint) -> Content

    @Environment(\.colorScheme) private var scheme
    @State private var palette: ArtworkPalette?

    var body: some View {
        content(CoverTint(palette: palette ?? ArtworkPalette.cached(url), scheme: scheme))
            .animation(.smooth, value: palette)
            .task(id: url) {
                guard let url else { return }
                let loaded = await ArtworkPalette.load(url)
                if !Task.isCancelled { palette = loaded }
            }
    }
}

extension EnvironmentValues {
    /// Fill of connected rows, so that they match a tinted page.
    @Entry var rowFill = Color.waveCard
}

extension View {
    /// `connectedRow` in the colour of the page.
    func tintedRow(index: Int, count: Int) -> some View { modifier(TintedRow(index: index, count: count, isListRow: false)) }

    /// `connectedListRow` in the colour of the page, with the insets that go with it.
    func tintedListRow(index: Int, count: Int) -> some View { modifier(TintedRow(index: index, count: count, isListRow: true)) }

    /// A row of a plain list that is not part of a connected group.
    func bareListRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Keeps long lines readable on an iPad.
    func readableWidth() -> some View { frame(maxWidth: 920).frame(maxWidth: .infinity) }

    /// The root of a tab: LastWave's background, no navigation bar, and nothing scrolling through the clock.
    func tabScreen() -> some View {
        background(Color.waveBackground, ignoresSafeAreaEdges: .all)
            .overlay(alignment: .top) {
                Color.clear.frame(height: 0).background(Color.waveBackground, ignoresSafeAreaEdges: .top)
            }
            .toolbar(.hidden, for: .navigationBar)
    }
}

private struct TintedRow: ViewModifier {
    let index: Int
    let count: Int
    let isListRow: Bool

    @Environment(\.rowFill) private var fill

    func body(content: Content) -> some View {
        let surface = fill.mask { Color.clear.connectedRow(index: index, count: count) }
        if isListRow {
            // Of two row backgrounds the inner one wins, so this cannot build on `bareListRow`.
            content
                .listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
                .listRowSeparator(.hidden)
                .listRowBackground(surface.padding(.horizontal, Metrics.margin))
        } else {
            content.background { surface }
        }
    }
}

/// How far a page has scrolled. A class, so that only the cover is redrawn while it moves.
@MainActor
@Observable
private final class ScrollDistance {
    var value: CGFloat = 0
}

/// A scrolling page under a cover as wide as the screen that melts into it.
struct CoverPage<Content: View>: View {
    let artworkURL: URL?
    let title: String
    /// The scroll view or list. It leaves the given height free above the name.
    @ViewBuilder let content: (CGFloat) -> Content

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var scroll = ScrollDistance()
    @State private var isTitleInBar = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let top = proxy.safeAreaInsets.top
            let gap = sizeClass == .regular ? Metrics.gridGap : max(0, width - top - 88)
            CoverColors(url: artworkURL) { tint in
                content(gap)
                    .environment(\.rowFill, tint.card)
                    .scrollContentBackground(.hidden)
                    .contentMargins(.horizontal, max(0, (width - 920) / 2), for: .scrollContent)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, distance in
                        scroll.value = distance
                        isTitleInBar = distance > gap + 32
                    }
                    .background {
                        ZStack(alignment: .top) {
                            tint.page
                            MeltingCover(url: artworkURL, width: width, isBlurred: sizeClass == .regular, scroll: scroll)
                            // Keeps the clock readable on any cover.
                            LinearGradient(colors: [tint.page.opacity(0.7), tint.page.opacity(0)], startPoint: .top, endPoint: .bottom)
                                .frame(height: top)
                        }
                        .ignoresSafeArea()
                    }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(isTitleInBar ? 1 : 0)
                    .animation(.smooth(duration: 0.2), value: isTitleInBar)
                    .accessibilityHidden(!isTitleInBar)
            }
        }
        .barOverCover(isPast: isTitleInBar)
    }
}

private struct MeltingCover: View {
    let url: URL?
    let width: CGFloat
    let isBlurred: Bool
    let scroll: ScrollDistance

    var body: some View {
        let height = isBlurred ? 420 : width
        // Pulling down stretches the cover instead of opening a gap above it.
        let pull = max(0, -scroll.value)
        cover
            .frame(width: width, height: height)
            .clipped()
            .mask {
                LinearGradient(
                    stops: [.init(color: .black, location: 0.45), .init(color: .black.opacity(CoverTint.coverBehindName), location: 0.78), .init(color: .clear, location: 0.96)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .opacity(isBlurred ? 0.6 : 1)
            .scaleEffect(1 + pull / height, anchor: .top)
            .offset(y: min(0, -scroll.value))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var cover: some View {
        if isBlurred {
            Artwork(url: url, side: Metrics.detailArtwork).blur(radius: 24).scaleEffect(width / Metrics.detailArtwork * 1.3)
        } else {
            // Slightly wider than the screen: `Artwork` rounds its corners, and here they belong outside.
            Artwork(url: url, side: width + 20)
        }
    }
}

private extension View {
    /// Leaves the bar clear while the cover is under it.
    @ViewBuilder
    func barOverCover(isPast: Bool) -> some View {
        if #available(iOS 26, *) {
            scrollEdgeEffectHidden(!isPast, for: .top)
        } else {
            toolbarBackgroundVisibility(isPast ? .visible : .hidden, for: .navigationBar)
        }
    }
}

/// Play as a wide pill, shuffle and download as circles beside it.
struct PlayBar: View {
    let tracks: [Track]
    var canDownload = true

    @Environment(AppServices.self) private var services
    @State private var starts = 0

    var body: some View {
        HStack(spacing: 12) {
            Button { start(shuffled: false) } label: { Label("Play", systemImage: "play.fill").labelStyle(.titleAndIcon) }
                .buttonStyle(WavePillStyle(fillsWidth: true))
            Button("Shuffle", systemImage: "shuffle") { start(shuffled: true) }
                .buttonStyle(WaveCircleStyle(side: 50))
            if canDownload { DownloadButton(tracks: tracks).buttonStyle(WaveCircleStyle(side: 50)) }
        }
        .disabled(tracks.isEmpty)
        .frame(maxWidth: 420)
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
    }

    private func start(shuffled: Bool) {
        services.player.play(tracks, shuffled: shuffled)
        starts += 1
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
