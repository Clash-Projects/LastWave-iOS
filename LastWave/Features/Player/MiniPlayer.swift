import SwiftUI

struct MiniPlayer: View {
    let tab: AppTab
    let zoom: Namespace.ID
    /// Squeezed between the minimised tab bar and Search.
    var isInline = false

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let player = services.player
        let track = player.current
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Artwork(url: track?.artworkURL, side: isInline ? 30 : 40)
                        .matchedTransitionSource(id: tab, in: zoom)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(track?.title ?? "Not Playing")
                            .font(.subheadline.weight(.medium))
                        if let detail = player.failureMessage ?? track?.artistLine {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the player")
            .accessibilityShowsLargeContentViewer { Label(track?.title ?? "Not Playing", systemImage: "music.note") }

            PlayPauseButton(size: 20)
                .frame(width: Metrics.minTapTarget)
            TransportButton(title: "Next", symbol: "forward.fill", size: 18) { player.next() }
                .frame(width: Metrics.minTapTarget)
        }
        .padding(.leading, isInline ? 8 : 12)
        .padding(.trailing, isInline ? 2 : 8)
        .disabled(track == nil)
        // The bar has a fixed height, as the tab bar does; larger sizes use the large content viewer.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { drag in
            if track != nil, drag.translation.height < -24, abs(drag.translation.height) > abs(drag.translation.width) { open() }
        })
        .task(id: track?.artworkURL) {
            // Ready before Now Playing opens, so its background does not change colour on screen.
            if let url = track?.artworkURL { _ = await ArtworkPalette.load(url) }
        }
    }

    private func open() { navigator.isNowPlayingOpen = true }
}
