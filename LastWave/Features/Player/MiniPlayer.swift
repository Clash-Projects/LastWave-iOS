import SwiftUI

/// The current song above the tabs, in the Apple Music shape: a floating
/// rounded bar (the system's glass accessory where iOS 26 provides one,
/// otherwise a quiet version of its cover's colour), a small rounded-square
/// cover, title over artist, play and next, and a thin progress line along
/// the bottom.
struct MiniPlayer: View {
    enum Place {
        case pill, aboveTabs
        /// In one row with the tab bar, which got small while scrolling.
        case besideTabs
    }

    static let height: CGFloat = 72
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
        HStack(spacing: 2) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Artwork(url: track?.artworkURL, side: place == .pill ? 50 : 36, track: track)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track?.title ?? "")
                            .font(.system(size: 15, weight: .semibold))
                            .truncationMode(.tail)
                        HStack(spacing: 5) {
                            if let track, case .done = services.downloads.state(for: track.id) {
                                Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(Color.waveAccent)
                                    .accessibilityLabel("Downloaded")
                            } else if let track, services.playCache.isCached(track.id) {
                                Image(systemName: "bolt.circle.fill").font(.caption2).foregroundStyle(Color.waveAccent)
                                    .accessibilityLabel("Cached for offline")
                            }
                            Text(player.failureMessage ?? track?.artistLine ?? "")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                                .truncationMode(.tail)
                            if player.failureMessage == nil, let quality = player.streamQuality {
                                Text(quality.bitChordBadge)
                                    .font(.system(size: 9, weight: .bold)).tracking(0.4)
                                    .foregroundStyle(Color.primary.opacity(0.55))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5) }
                                    .fixedSize()
                            }
                        }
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

            PlayPauseButton(size: 27).frame(width: Metrics.minTapTarget)
            if place != .besideTabs {
                HapticButton(title: "Next", symbol: "forward.fill") { player.next() }
                    .buttonStyle(TransportStyle(size: 24))
                    .frame(width: Metrics.minTapTarget)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.bottom, place == .pill ? 8 : 0)
        .frame(height: place == .pill ? Self.height : nil)
        .frame(maxHeight: place == .pill ? nil : .infinity)
        .overlay(alignment: .bottom) { ProgressLine().padding(.horizontal, 20).padding(.bottom, 7) }
        .bar(surface, zoom: zoom, hasGlass: place == .pill)
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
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

/// By itself, since it redraws twice a second. A thin accent line on a
/// quiet track, as Apple Music draws it along the mini player's foot.
private struct ProgressLine: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        Capsule()
            .fill(.primary.opacity(0.16))
            .overlay {
                Rectangle()
                    .fill(Color.waveAccent)
                    .scaleEffect(x: player.duration > 0 ? min(1, max(0, player.position / player.duration)) : 0, anchor: .leading)
            }
            .clipShape(.capsule)
            .frame(height: 3)
            .accessibilityHidden(true)
    }
}

private extension View {
    /// The floating bar's surface: glass where the system offers it, a
    /// rounded rectangle with a hairline edge and a soft shadow before that.
    @ViewBuilder
    func bar(_ surface: Color, zoom: Namespace.ID, hasGlass: Bool) -> some View {
        if #available(iOS 26, *) {
            let source = matchedTransitionSource(id: MiniPlayer.zoomID, in: zoom) { $0.clipShape(.rect(cornerRadius: 16, style: .continuous)) }
            // The system's bar brings its own glass.
            if hasGlass { source.background(surface.opacity(0.35), in: .capsule).liquidGlass(or: surface).overlay { Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 0.5) }.shadow(color: .black.opacity(0.18), radius: 18, y: 7) } else { source }
        } else {
            background(surface, in: .rect(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                }
                .zoomSource(in: zoom, surface: surface)
                .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
        }
    }

    @ViewBuilder
    func zoomSource(in zoom: Namespace.ID, surface: Color) -> some View {
        if #available(iOS 18, *) {
            matchedTransitionSource(id: MiniPlayer.zoomID, in: zoom) { $0.background(surface).clipShape(.rect(cornerRadius: 16, style: .continuous)) }
        } else {
            self
        }
    }
}
