import SwiftUI
import WidgetKit

/// Shows the widget and Live Activity views inside the app, so CI can photograph them.
/// The views are the real ones; the backgrounds, margins and the island's shape stand in for the system's.
struct WidgetPreviewScreen: View {
    enum Content { case widgets, liveActivity }

    let content: Content

    @State private var covers: [Track.ID: UIImage] = [:]

    var body: some View {
        GeometryReader { proxy in
            let sizes = SystemSizes(screen: CGSize(
                width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            ))
            ScrollView {
                VStack(spacing: 14) {
                    switch content {
                    case .widgets: widgets(sizes)
                    case .liveActivity: activities(sizes)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
        .background(Color(.systemGray4))
        .task {
            for track in DemoContent.tracks.prefix(5) { covers[track.id] = await NowPlayingBridge.cover(for: track) }
        }
    }

    // MARK: Widgets

    @ViewBuilder
    private func widgets(_ sizes: SystemSizes) -> some View {
        HStack(spacing: 14) {
            homeWidget(.systemSmall, "Small", sample(0), sizes)
            homeWidget(.systemSmall, "Small, empty", .empty, sizes)
        }
        homeWidget(.systemMedium, "Medium", sample(0), sizes)
        homeWidget(.systemMedium, "Medium, paused, long title", sample(4, isPlaying: false), sizes)
        HStack(spacing: 14) {
            lockWidget(.accessoryCircular, "Circular", sample(0), sizes.circular)
            lockWidget(.accessoryRectangular, "Rectangular", sample(0), sizes.rectangular)
        }
        lockWidget(.accessoryInline, "Inline", sample(0), sizes.inline)
    }

    private func homeWidget(_ family: WidgetFamily, _ caption: String, _ snapshot: PlaybackSnapshot, _ sizes: SystemSizes) -> some View {
        captioned(caption) {
            let size = family == .systemSmall ? CGSize(width: sizes.small, height: sizes.small) : sizes.medium
            NowPlayingWidgetContent(family: family, snapshot: snapshot, artwork: cover(snapshot))
                .padding(16)
                .frame(width: size.width, height: size.height)
                .background(.background, in: .rect(cornerRadius: 24, style: .continuous))
        }
    }

    private func lockWidget(_ family: WidgetFamily, _ caption: String, _ snapshot: PlaybackSnapshot, _ size: CGSize) -> some View {
        captioned(caption) {
            NowPlayingWidgetContent(family: family, snapshot: snapshot, artwork: nil)
                .frame(width: size.width, height: size.height)
                .padding(8)
                .background(.black, in: .rect(cornerRadius: 24, style: .continuous))
                .environment(\.colorScheme, .dark)
        }
    }

    // MARK: Live Activity

    @ViewBuilder
    private func activities(_ sizes: SystemSizes) -> some View {
        lockScreenActivity("Lock Screen", sample(0), lyricLine: DemoContent.lyrics.lines.first?.text, sizes)
        lockScreenActivity("Lock Screen, paused, long title", sample(4, isPlaying: false), lyricLine: nil, sizes)

        let snapshot = sample(0)
        let artwork = cover(snapshot)
        HStack(spacing: 14) {
            captioned("Island, compact") {
                HStack(spacing: 0) {
                    WidgetCover(image: artwork, side: 24)
                    Color.clear.frame(width: 126)
                    ActivityWaveform(isPlaying: true)
                }
                .padding(.horizontal, 8)
                .frame(height: 36.67)
                .island(cornerRadius: 18.33)
            }
            captioned("Minimal") {
                WidgetCover(image: artwork, side: 24, isCircle: true)
                    .frame(width: 36.67, height: 36.67)
                    .island(cornerRadius: 18.33)
            }
        }
        captioned("Island, expanded") {
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    WidgetCover(image: artwork, side: 56)
                    // The title sits below the camera.
                    ActivityTitle(snapshot: snapshot).padding(.top, 14)
                    ActivityWaveform(isPlaying: true).font(.title3)
                }
                ActivityControls(snapshot: snapshot)
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 8, trailing: 20))
            .frame(width: sizes.activityWidth)
            .frame(maxHeight: 160)
            .island(cornerRadius: 44)
        }
    }

    private func lockScreenActivity(
        _ caption: String, _ snapshot: PlaybackSnapshot, lyricLine: String?, _ sizes: SystemSizes
    ) -> some View {
        captioned(caption) {
            LockScreenActivityView(snapshot: snapshot, lyricLine: lyricLine, artwork: cover(snapshot))
                .frame(width: sizes.activityWidth)
                .frame(maxHeight: 160)
                .background(.background, in: .rect(cornerRadius: 24, style: .continuous))
        }
    }

    // MARK: Parts

    private func captioned(_ caption: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 4) {
            content()
            Text(caption).font(.caption).foregroundStyle(.primary)
        }
    }

    private func sample(_ index: Int, isPlaying: Bool = true) -> PlaybackSnapshot {
        let track = DemoContent.tracks[index]
        return PlaybackSnapshot(
            current: .init(id: track.id, title: track.title, artist: track.artistLine),
            isPlaying: isPlaying, isLiked: isPlaying, duration: track.duration ?? 0, position: 74
        )
    }

    private func cover(_ snapshot: PlaybackSnapshot) -> UIImage? { snapshot.current.flatMap { covers[$0.id] } }
}

private extension View {
    func island(cornerRadius: CGFloat) -> some View {
        background(.black, in: .rect(cornerRadius: cornerRadius, style: .continuous))
            .environment(\.colorScheme, .dark)
    }
}

/// Points, from Apple's Human Interface Guidelines. A screen they do not list gets the nearest smaller one's sizes.
private struct SystemSizes {
    var small: CGFloat
    var medium: CGSize
    var circular: CGSize
    var rectangular: CGSize
    var inline: CGSize
    var activityWidth: CGFloat
}

private extension SystemSizes {
    init(screen: CGSize) {
        func fill(_ small: CGFloat, _ mediumWidth: CGFloat, _ circular: CGFloat, _ rectangularWidth: CGFloat, _ inlineWidth: CGFloat) -> Self {
            Self(
                small: small, medium: CGSize(width: mediumWidth, height: small),
                circular: CGSize(width: circular, height: circular), rectangular: CGSize(width: rectangularWidth, height: circular),
                inline: CGSize(width: inlineWidth, height: 26), activityWidth: screen.width - 22
            )
        }
        self = switch (screen.width, screen.height) {
        case (744..., _): Self(
            small: 155, medium: CGSize(width: 342, height: 155), circular: CGSize(width: 72, height: 72),
            rectangular: CGSize(width: 160, height: 72), inline: CGSize(width: 234, height: 26), activityWidth: 425
        )
        case (428..., _): fill(170, 364, 76, 172, 257)
        case (414..., _): fill(169, 360, 76, 160, 248)
        case (390..., _): fill(158, 338, 72, 160, 234)
        case (_, 700...): fill(155, 329, 72, 157, 225)
        default: fill(148, 321, 68, 153, 225)
        }
    }
}
