import AppIntents
import SwiftUI
import WidgetKit

/// Everything inside a widget of the given family, without its background and margins.
struct NowPlayingWidgetContent: View {
    let family: WidgetFamily
    let snapshot: PlaybackSnapshot
    let artwork: UIImage?
    /// The app was signed without an App Group, so nothing it plays can be known here.
    var isCutOff = false

    private var emptyTitle: String { isCutOff ? "Not Connected" : "Nothing Playing" }

    var body: some View {
        if let item = snapshot.current {
            switch family {
            case .systemMedium: MediumNowPlaying(item: item, snapshot: snapshot, artwork: artwork)
            case .accessoryCircular: CircularNowPlaying(snapshot: snapshot)
            case .accessoryRectangular: RectangularNowPlaying(item: item, snapshot: snapshot)
            case .accessoryInline: Label("\(item.title) · \(item.artist)", systemImage: snapshot.isPlaying ? "waveform" : "pause.fill")
            default: SmallNowPlaying(item: item, snapshot: snapshot, artwork: artwork)
            }
        } else {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "music.note").font(.title2)
                }
                .accessibilityLabel(emptyTitle)
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Text(emptyTitle).font(.headline).widgetAccentable()
                    Text(isCutOff ? "Sign with App Groups" : "Open LastWave").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .accessoryInline: Label(emptyTitle, systemImage: "music.note")
            case _ where isCutOff: CutOff(title: emptyTitle)
            default: NothingPlaying()
            }
        }
    }
}

private struct SmallNowPlaying: View {
    let item: PlaybackSnapshot.Item
    let snapshot: PlaybackSnapshot
    let artwork: UIImage?

    /// False in StandBy, where the widget is read from across the room.
    @Environment(\.showsWidgetContainerBackground) private var hasBackground

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                WidgetCover(image: artwork).frame(maxWidth: 76, alignment: .leading)
                Spacer(minLength: 0)
                WidgetPlayPauseButton(isPlaying: snapshot.isPlaying, size: 17)
                    .padding([.top, .trailing], -4)
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            Group {
                Text(item.title)
                    .font(hasBackground ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
                    .widgetAccentable()
                Text(item.artist)
                    .font(hasBackground ? .caption : .subheadline)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .layoutPriority(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct MediumNowPlaying: View {
    let item: PlaybackSnapshot.Item
    let snapshot: PlaybackSnapshot
    let artwork: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            WidgetCover(image: artwork)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8).widgetAccentable()
                Text(item.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                PlaybackProgress(snapshot: snapshot)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    CommandButton("Previous", symbol: "backward.fill", size: 18, intent: PreviousTrackIntent())
                    Spacer(minLength: 0)
                    WidgetPlayPauseButton(isPlaying: snapshot.isPlaying, size: 18, width: 44)
                    Spacer(minLength: 0)
                    CommandButton("Next", symbol: "forward.fill", size: 18, intent: NextTrackIntent())
                    Spacer(minLength: 0)
                    LikeButton(isLiked: snapshot.isLiked, size: 20)
                }
                // Lines the symbols up with the text while the targets stay 44 wide.
                .padding(.horizontal, -8)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

private struct CircularNowPlaying: View {
    let snapshot: PlaybackSnapshot

    var body: some View {
        Button(intent: TogglePlaybackIntent()) {
            ZStack {
                AccessoryWidgetBackground()
                PlaybackProgress(snapshot: snapshot).progressViewStyle(.circular)
                Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .contentTransition(.symbolEffect(.replace))
                    .widgetAccentable()
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(snapshot.isPlaying ? "Pause" : "Play")
    }
}

private struct RectangularNowPlaying: View {
    let item: PlaybackSnapshot.Item
    let snapshot: PlaybackSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title).font(.headline).widgetAccentable()
            Text(item.artist).foregroundStyle(.secondary)
            PlaybackProgress(snapshot: snapshot)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CutOff: View {
    let title: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle").font(.title2).foregroundStyle(.secondary)
            Text(title).font(.subheadline.weight(.semibold)).widgetAccentable()
            Text("Install LastWave again and sign it with App Groups turned on.").font(.caption).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NothingPlaying: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary)
            Text("Nothing Playing").font(.subheadline.weight(.semibold)).widgetAccentable()
            Link(destination: AppLink.home) {
                Text("Open LastWave")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .foregroundStyle(Color.primary)
                    .background(.fill.secondary, in: .capsule)
                    .frame(minHeight: 44)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
