import SwiftUI

/// The Live Activity on the Lock Screen. The system cuts it off at 160 points.
struct LockScreenActivityView: View {
    let snapshot: PlaybackSnapshot
    let lyricLine: String?
    let artwork: UIImage?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                WidgetCover(image: artwork, side: 56)
                VStack(alignment: .leading, spacing: 0) {
                    ActivityTitle(snapshot: snapshot)
                    if let lyricLine {
                        Text(lyricLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LikeButton(isLiked: snapshot.isLiked, size: 20).padding(.trailing, -10)
            }
            .padding(.bottom, 10)
            ActivityControls(snapshot: snapshot)
        }
        .padding([.horizontal, .top], 14)
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// Song and artist; also the centre of the expanded Dynamic Island.
struct ActivityTitle: View {
    let snapshot: PlaybackSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(snapshot.current?.title ?? "").font(.headline)
            Text(snapshot.current?.artist ?? "").font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Progress and transport; also the bottom of the expanded Dynamic Island.
struct ActivityControls: View {
    let snapshot: PlaybackSnapshot

    var body: some View {
        VStack(spacing: 4) {
            PlaybackProgress(snapshot: snapshot)
            HStack(spacing: 20) {
                CommandButton("Previous", symbol: "backward.fill", size: 20, intent: PreviousTrackIntent())
                WidgetPlayPauseButton(isPlaying: snapshot.isPlaying, size: 20, width: 108)
                CommandButton("Next", symbol: "forward.fill", size: 20, intent: NextTrackIntent())
            }
        }
    }
}

/// The trailing side of the Dynamic Island.
struct ActivityWaveform: View {
    let isPlaying: Bool

    var body: some View {
        Image(systemName: "waveform")
            .foregroundStyle(isPlaying ? .primary : .secondary)
            .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }
}
