import SwiftUI

struct NowPlayingView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private static let inset: CGFloat = 24

    var body: some View {
        let track = services.player.current
        GeometryReader { proxy in
            let isWide = horizontalSizeClass == .regular || proxy.size.width > proxy.size.height
            VStack(spacing: 0) {
                Grabber()
                if let track {
                    if isWide {
                        HStack(spacing: 40) {
                            controls(for: track, panel: nil)
                                .frame(maxWidth: min(600, proxy.size.height * 0.55))
                            if let panel = navigator.nowPlayingPanel {
                                PlayerPanel(panel: panel, track: track)
                                    .frame(maxWidth: .infinity)
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 40)
                    } else {
                        controls(for: track, panel: navigator.nowPlayingPanel)
                            .padding(.horizontal, Self.inset)
                    }
                }
            }
        }
        .background { PlayerBackground(artworkURL: track?.artworkURL).ignoresSafeArea() }
        .foregroundStyle(.white)
        .tint(.white)
        .preferredColorScheme(.dark)
        .accessibilityAction(.escape) { navigator.isNowPlayingOpen = false }
        .onChange(of: track == nil) { _, isEmpty in
            if isEmpty { navigator.isNowPlayingOpen = false }
        }
    }

    /// The cover shrinks first; when that is not enough, the volume row goes.
    private func controls(for track: Track, panel: Navigator.NowPlayingPanel?) -> some View {
        ViewThatFits(in: .vertical) {
            column(for: track, panel: panel, showsVolume: true)
            column(for: track, panel: panel, showsVolume: false)
        }
    }

    private func column(for track: Track, panel: Navigator.NowPlayingPanel?, showsVolume: Bool) -> some View {
        let isCompact = panel != nil
        // One cover and one title in both layouts, so they glide between them.
        let layout = isCompact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 24))
        return VStack(spacing: 0) {
            if !isCompact { Spacer(minLength: 0) }
            layout {
                Cover(url: track.artworkURL, isCompact: isCompact)
                TrackHeading(track: track)
            }
            .layoutPriority(1)
            if let panel {
                PlayerPanel(panel: panel, track: track)
                    .frame(minHeight: 160, idealHeight: 160, maxHeight: .infinity)
                    .padding(.top, 12)
                    .layoutPriority(1)
                    .transition(.opacity)
            }
            Spacer(minLength: 16)
            Scrubber()
            Spacer(minLength: 8)
            TransportRow()
            Spacer(minLength: 8)
            if showsVolume {
                VolumeRow()
                Spacer(minLength: 8)
            }
            BottomRow()
        }
        .padding(.bottom, 8)
    }
}

private struct Grabber: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button { navigator.isNowPlayingOpen = false } label: {
            Capsule()
                .fill(.white.opacity(0.45))
                .frame(width: 36, height: 5)
                .contentShape(Rectangle().inset(by: -20))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Player")
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}

private struct Cover: View {
    let url: URL?
    /// Small, beside the title.
    let isCompact: Bool

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLarge = isCompact || reduceMotion || services.player.looksPlaying
        Artwork(url: url, side: isCompact ? 64 : nil)
            .frame(minHeight: isCompact ? nil : 160, idealHeight: isCompact ? nil : 160)
            .shadow(color: .black.opacity(0.35), radius: isCompact ? 8 : 24, y: isCompact ? 4 : 12)
            .scaleEffect(isLarge ? 1 : 0.86)
            .animation(.smooth, value: isLarge)
    }
}

private struct TrackHeading: View {
    let track: Track

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var likes = 0

    var body: some View {
        let isLiked = services.library.isLiked(track.id)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    MarqueeText(text: track.title)
                    if track.isExplicit { ExplicitBadge().foregroundStyle(.white.opacity(0.7)) }
                }
                .font(.title3.weight(.semibold))
                subtitle
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 0) {
                Button {
                    services.library.setLiked(track, !isLiked)
                    if !isLiked { likes += 1 }
                } label: {
                    CircleSymbol(name: isLiked ? "heart.fill" : "heart")
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(isLiked ? "Remove from Liked Songs" : "Like")
                .sensoryFeedback(.success, trigger: likes)

                Menu {
                    TrackMenu(track: track)
                    Section {
                        SpeedPicker()
                        Menu("Sleep Timer", systemImage: "moon.zzz") { SleepTimerOptions() }
                    }
                } label: {
                    CircleSymbol(name: "ellipsis")
                }
                .accessibilityLabel("More")
            }
            .padding(.trailing, -6)
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if let message = services.player.failureMessage {
            Label(message, systemImage: "exclamationmark.triangle.fill")
        } else if let artist = track.artists.first, let id = artist.id {
            Button(track.artistLine) { navigator.open(.artist(ArtistSummary(id: id, name: artist.name))) }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the artist")
        } else {
            Text(track.artistLine)
        }
    }
}

/// A 32 pt glass circle with a full-size target.
private struct CircleSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .contentTransition(.symbolEffect(.replace))
            .animation(.snappy, value: name)
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .floatingGlass(in: .circle, interactive: true)
            .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
            .contentShape(.rect)
    }
}

/// One line that slides to its end every few seconds when it does not fit.
private struct MarqueeText: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullWidth: CGFloat = 0
    @State private var visibleWidth: CGFloat = 0
    @State private var offset: CGFloat = 0

    private static let gap: CGFloat = 40

    private var scrolls: Bool { !reduceMotion && visibleWidth > 0 && fullWidth > visibleWidth + 1 }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .opacity(scrolls ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { visibleWidth = $0 }
            .background {
                Text(text)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if scrolls {
                    HStack(spacing: Self.gap) {
                        Text(text)
                        Text(text)
                    }
                    .fixedSize()
                    .offset(x: offset)
                }
            }
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    if scrolls { LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .task(id: scrolls ? fullWidth : 0) {
                offset = 0
                guard scrolls else { return }
                let distance = fullWidth + Self.gap
                let duration = distance / 30
                while (try? await Task.sleep(for: .seconds(4))) != nil {
                    withAnimation(.linear(duration: duration)) { offset = -distance }
                    guard (try? await Task.sleep(for: .seconds(duration))) != nil else { return }
                    offset = 0
                }
            }
    }
}

private struct BottomRow: View {
    var body: some View {
        HStack(spacing: 0) {
            PanelButton(panel: .lyrics, title: "Lyrics", symbol: "quote.bubble", activeSymbol: "quote.bubble.fill")
            AirPlayButton()
                .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                .frame(maxWidth: .infinity)
            PanelButton(panel: .queue, title: "Queue", symbol: "list.bullet", activeSymbol: "list.bullet")
        }
    }
}

private struct PanelButton: View {
    let panel: Navigator.NowPlayingPanel
    let title: LocalizedStringKey
    let symbol: String
    let activeSymbol: String

    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isActive = navigator.nowPlayingPanel == panel
        Button {
            withAnimation(reduceMotion ? nil : .smooth) { navigator.nowPlayingPanel = isActive ? nil : panel }
        } label: {
            Image(systemName: isActive ? activeSymbol : symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isActive ? .black : .white)
                .frame(width: 38, height: 38)
                .background(.white.opacity(isActive ? 1 : 0), in: .circle)
                .frame(minWidth: Metrics.minTapTarget, minHeight: Metrics.minTapTarget)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .frame(maxWidth: .infinity)
    }
}

private struct PlayerPanel: View {
    let panel: Navigator.NowPlayingPanel
    let track: Track

    var body: some View {
        switch panel {
        case .lyrics: LyricsPanel(track: track)
        case .queue: QueuePanel()
        }
    }
}
