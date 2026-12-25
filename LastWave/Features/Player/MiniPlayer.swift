import SwiftUI

/// The current song above the tabs: in the system's bar, or as a pill of its own, before iOS 26 on a quiet version of its cover's colour.
struct MiniPlayer: View {
    enum Place {
        case pill, aboveTabs
        /// In one row with the tab bar, which got small while scrolling.
        case besideTabs
    }

    static let height: CGFloat = 64
    static let zoomID = "player"

    let zoom: Namespace.ID
    var place = Place.pill

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var palette: ArtworkPalette?
    @GestureState private var pull: CGFloat = 0

    var body: some View {
        let player = services.player
        let track = player.current
        let surface = Color((palette ?? ArtworkPalette.cached(track?.artworkURL) ?? .neutral).surface(for: scheme))
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Artwork(url: track?.artworkURL, side: place == .pill ? 48 : 34, isCircle: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track?.title ?? "")
                            .font(.subheadline.weight(.semibold))
                        Text(player.failureMessage ?? track?.artistLine ?? "")
                            .font(.caption)
                            .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                    }
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .offset(x: reduceMotion ? 0 : pull * 0.3)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the player")
            .accessibilityShowsLargeContentViewer { Label(track?.title ?? "", systemImage: "music.note") }

            PlayPauseButton(size: 22).frame(width: Metrics.minTapTarget)
            if place != .besideTabs {
                HapticButton(title: "Next", symbol: "forward.fill") { player.next() }
                    .buttonStyle(TransportStyle(size: 20))
                    .frame(width: Metrics.minTapTarget)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: place == .pill ? Self.height : nil)
        .frame(maxHeight: place == .pill ? nil : .infinity)
        .overlay(alignment: .bottom) { ProgressLine().padding(.horizontal, 30).padding(.bottom, 3) }
        .pill(surface, zoom: zoom, hasGlass: place == .pill)
        .contentShape(.capsule)
        // The bar has a fixed height; larger sizes use the large content viewer, as a system tab bar does.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // Before the buttons, so that a swipe that starts on one does not press it.
        .highPriorityGesture(
            DragGesture(minimumDistance: 16)
                .updating($pull) { drag, pull, _ in pull = drag.translation.width }
                .onEnded { swipe($0.translation) }
        )
        .animation(.smooth, value: pull == 0)
        .animation(.smooth, value: palette)
        .loadPalette(of: track?.artworkURL, into: $palette)
    }

    private func open() { navigator.isNowPlayingOpen = true }

    private func swipe(_ distance: CGSize) {
        if abs(distance.height) > abs(distance.width) {
            if distance.height < -24 { open() }
        } else if distance.width < -56 {
            services.player.next()
        } else if distance.width > 56 {
            services.player.previous()
        }
    }
}

/// By itself, since it redraws twice a second.
private struct ProgressLine: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        Capsule()
            .fill(.primary.opacity(0.12))
            .overlay {
                Rectangle()
                    .fill(.primary.opacity(0.8))
                    .scaleEffect(x: player.duration > 0 ? min(1, max(0, player.position / player.duration)) : 0, anchor: .leading)
            }
            .clipShape(.capsule)
            .frame(height: 2)
            .accessibilityHidden(true)
    }
}

private extension View {
    @ViewBuilder
    func pill(_ surface: Color, zoom: Namespace.ID, hasGlass: Bool) -> some View {
        if #available(iOS 26, *) {
            let source = matchedTransitionSource(id: MiniPlayer.zoomID, in: zoom) { $0.clipShape(.rect(cornerRadius: MiniPlayer.height / 2)) }
            // The system's bar brings its own glass.
            if hasGlass { source.liquidGlass(or: surface) } else { source }
        } else {
            background(surface, in: .capsule)
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                .zoomSource(in: zoom, surface: surface)
                .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
        }
    }

    @ViewBuilder
    func zoomSource(in zoom: Namespace.ID, surface: Color) -> some View {
        if #available(iOS 18, *) {
            matchedTransitionSource(id: MiniPlayer.zoomID, in: zoom) { $0.background(surface).clipShape(.rect(cornerRadius: MiniPlayer.height / 2)) }
        } else {
            self
        }
    }
}
