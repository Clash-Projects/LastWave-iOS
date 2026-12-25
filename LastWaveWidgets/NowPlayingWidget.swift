import SwiftUI
import WidgetKit

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: PlaybackSnapshot.widgetKind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("See and control what's playing.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        NowPlayingWidgetContent(family: family, snapshot: entry.snapshot, artwork: entry.artwork, isCutOff: SharedContainer.url == nil)
            .containerBackground(.background, for: .widget)
            .widgetURL(entry.snapshot.current == nil ? AppLink.home : AppLink.nowPlaying)
    }
}

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let snapshot: PlaybackSnapshot
    var artwork: UIImage?
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry { NowPlayingEntry(date: .now, snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        let snapshot = SharedContainer.loadSnapshot()
        completion(NowPlayingEntry(
            date: .now,
            snapshot: context.isPreview && snapshot.current == nil ? .sample : snapshot,
            artwork: cover(for: snapshot, in: context)
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        let snapshot = SharedContainer.loadSnapshot()
        let artwork = cover(for: snapshot, in: context)
        let entries = snapshot.timeline(from: .now).map { NowPlayingEntry(date: $0.date, snapshot: $0.snapshot, artwork: artwork) }
        // The app reloads the widget when something changes.
        completion(Timeline(entries: entries, policy: .never))
    }

    private func cover(for snapshot: PlaybackSnapshot, in context: Context) -> UIImage? {
        switch context.family {
        case .systemSmall, .systemMedium: SharedArtwork.image(for: snapshot.current?.id, side: 150)
        default: nil
        }
    }
}
