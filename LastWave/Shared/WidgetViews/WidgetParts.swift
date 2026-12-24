import AppIntents
import SwiftUI
import WidgetKit

/// `Artwork` for widgets, which cannot download.
struct WidgetCover: View {
    let image: UIImage?
    /// Nil fills the space it is offered.
    var side: CGFloat?
    var isCircle = false

    var body: some View {
        picture
            .aspectRatio(1, contentMode: .fit)
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { shape.stroke(.primary.opacity(0.08), lineWidth: 0.5) }
            .accessibilityHidden(true)
    }

    // The same corners as `Metrics.artworkRadius`, which the extension cannot see.
    private var shape: AnyShape {
        isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: (side ?? 100) < 60 ? 6 : 10, style: .continuous))
    }

    @ViewBuilder
    private var picture: some View {
        if let image {
            Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor)
        } else {
            Rectangle().fill(.quaternary).overlay {
                Image(systemName: "music.note").resizable().scaledToFit().scaleEffect(0.4).foregroundStyle(.secondary)
            }
        }
    }
}

/// Moves by itself while playing.
struct PlaybackProgress: View {
    let snapshot: PlaybackSnapshot

    var body: some View {
        Group {
            if let interval = snapshot.playingInterval {
                ProgressView(timerInterval: interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            } else {
                ProgressView(value: snapshot.progress)
            }
        }
        .tint(.primary)
        .accessibilityLabel("Song progress")
    }
}

struct CommandButton<Command: AppIntent>: View {
    let title: LocalizedStringKey
    let symbol: String
    let size: CGFloat
    let intent: Command

    init(_ title: LocalizedStringKey, symbol: String, size: CGFloat, intent: Command) {
        self.title = title
        self.symbol = symbol
        self.size = size
        self.intent = intent
    }

    var body: some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct WidgetPlayPauseButton: View {
    let isPlaying: Bool
    let size: CGFloat

    var body: some View {
        CommandButton(isPlaying ? "Pause" : "Play", symbol: isPlaying ? "pause.fill" : "play.fill", size: size, intent: TogglePlaybackIntent())
    }
}

struct LikeButton: View {
    let isLiked: Bool
    let size: CGFloat

    var body: some View {
        CommandButton(isLiked ? "Remove from Liked Songs" : "Like", symbol: isLiked ? "heart.fill" : "heart", size: size, intent: ToggleLikeIntent())
    }
}
