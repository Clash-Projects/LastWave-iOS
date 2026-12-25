import ActivityKit
import SwiftUI
import WidgetKit

struct NowPlayingActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlaybackActivityAttributes.self) { context in
            LockScreenActivityView(
                snapshot: shownSnapshot(context), lyricLine: context.state.lyricLine, artwork: cover(context, side: 56)
            )
            .widgetURL(AppLink.nowPlaying)
        } dynamicIsland: { context in
            let snapshot = shownSnapshot(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { WidgetCover(image: cover(context, side: 56), side: 56) }
                DynamicIslandExpandedRegion(.trailing) { ActivityWaveform(isPlaying: snapshot.isPlaying).font(.title3) }
                DynamicIslandExpandedRegion(.center) { ActivityTitle(snapshot: snapshot) }
                DynamicIslandExpandedRegion(.bottom) { ActivityControls(snapshot: snapshot) }
            } compactLeading: {
                WidgetCover(image: cover(context, side: 24), side: 24)
            } compactTrailing: {
                ActivityWaveform(isPlaying: snapshot.isPlaying)
            } minimal: {
                WidgetCover(image: cover(context, side: 24), side: 24, isCircle: true)
            }
            .widgetURL(AppLink.nowPlaying)
        }
    }

    /// A stale activity means the app went away while the song ran out.
    private func shownSnapshot(_ context: ActivityViewContext<PlaybackActivityAttributes>) -> PlaybackSnapshot {
        context.isStale ? context.state.snapshot.ended : context.state.snapshot
    }

    private func cover(_ context: ActivityViewContext<PlaybackActivityAttributes>, side: CGFloat) -> UIImage? {
        SharedArtwork.image(for: context.state.trackID, side: side) ?? context.state.cover.flatMap(UIImage.init(data:))
    }
}
