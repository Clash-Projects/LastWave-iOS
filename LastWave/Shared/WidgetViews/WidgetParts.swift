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

    private var shape: AnyShape {
        isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: min(18, (side ?? 100) * 0.24), style: .continuous))
    }

    @ViewBuilder
    private var picture: some View {
        if let image {
            let cover = Image(uiImage: image).resizable()
            if #available(iOS 18, *) { cover.widgetAccentedRenderingMode(.fullColor) } else { cover }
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
    /// Set for LastWave's wide pill, nil for a round button.
    var width: CGFloat?

    var body: some View {
        Button(intent: TogglePlaybackIntent()) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: width ?? 36, height: 36)
                .background(.fill.secondary, in: .capsule)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

struct LikeButton: View {
    let isLiked: Bool
    let size: CGFloat

    var body: some View {
        CommandButton(isLiked ? "Remove from Liked Songs" : "Like", symbol: isLiked ? "heart.fill" : "heart", size: size, intent: ToggleLikeIntent())
    }
}
