import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

/// Tells widgets and the Live Activity what is playing, and carries out what their buttons ask for.
/// Lives as long as the app. Call `start()` in `App.init`: a widget button can launch the app without any scene.
@MainActor
final class NowPlayingBridge {
    private typealias ContentState = PlaybackActivityAttributes.ContentState

    /// What widgets were last given.
    private(set) var snapshot: PlaybackSnapshot?
    var reloadWidgets: () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: PlaybackSnapshot.widgetKind) }

    private let player: any PlayerControlling
    private let library: any LibraryStoring
    private let lyrics: any LyricsProviding
    private let settings: AppSettings

    private var artworkTask: Task<Void, Never>?
    private var isWaitingForArtwork = false
    private var coveredTrack: Track?
    private var tinyCover: Data?

    private let authorization = ActivityAuthorizationInfo()
    private var activity: Activity<PlaybackActivityAttributes>?
    private var sentState: ContentState?
    private var wasSwipedAway = false
    /// Keeps activity updates in order.
    private var activityWork: Task<Void, Never>?

    private var lyricsTask: Task<Void, Never>?
    private var lyricsTrackID: Track.ID?
    private var lyricLines: [LyricLine] = []

    init(player: any PlayerControlling, library: any LibraryStoring, lyrics: any LyricsProviding, settings: AppSettings) {
        self.player = player
        self.library = library
        self.lyrics = lyrics
        self.settings = settings
    }

    func start() {
        PlaybackCommandRouter.handler = { [weak self] command in await self?.perform(command) }

        let leftovers = Activity<PlaybackActivityAttributes>.activities.map(\.id)
        enqueue { await Self.end(leftovers) }

        // An activity that could not start in the background gets its chance here.
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sentState = nil
                self?.refresh()
            }
        }
        // Not right away: `UIApplication.shared` does not exist yet during `App.init`.
        Task { observe() }
    }

    private func observe() {
        withObservationTracking {
            _ = player.position
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe() }
        }
    }

    private func perform(_ command: PlaybackCommand) async {
        switch command {
        case .togglePlayPause: player.togglePlayPause()
        case .next: player.next()
        case .previous: player.previous()
        case .toggleLike:
            if let track = player.current { library.setLiked(track, !library.isLiked(track.id)) }
        case .playLiked:
            if !library.liked.isEmpty { player.play(library.liked, startingAt: 0) }
        case .openWrapped:
            PlaybackCommandRouter.pendingWrapped = true
            NotificationCenter.default.post(name: .lastWaveOpenWrapped, object: nil)
        }
        refresh()
        // The widget redraws when this returns, so give the new cover up to a second to arrive.
        for _ in 0..<20 where isWaitingForArtwork { try? await Task.sleep(for: .milliseconds(50)) }
        await activityWork?.value
    }

    private func refresh(redraw: Bool = false) {
        let new = makeSnapshot(at: .now)
        if redraw || snapshot.map({ new.needsRedraw(after: $0) }) ?? true {
            snapshot = new
            try? SharedContainer.save(new)
            reloadWidgets()
        }
        let track = player.current
        if track?.id != coveredTrack?.id { tinyCover = nil }
        if track?.id != coveredTrack?.id || track?.artworkURL != coveredTrack?.artworkURL {
            coveredTrack = track
            shareArtwork()
        }
        updateActivity()
    }

    private func makeSnapshot(at now: Date) -> PlaybackSnapshot {
        guard let track = player.current else { return PlaybackSnapshot(updatedAt: now) }
        // In clock time, so progress that runs on a timer is right at any playback speed.
        func seconds(_ time: TimeInterval) -> TimeInterval {
            time.isFinite ? max(0, time) / Double(player.rate > 0 ? player.rate : 1) : 0
        }
        let isLoading = player.state == .loading
        var new = PlaybackSnapshot(
            current: .init(id: track.id, title: track.title, artist: track.artistLine),
            isPlaying: player.isPlaying || isLoading,
            isLiked: library.isLiked(track.id),
            duration: seconds(player.duration > 0 ? player.duration : track.duration ?? 0),
            position: seconds(player.livePosition(at: now)),
            updatedAt: now
        )
        // Buffering is not a seek: leave the progress alone until sound is back.
        if isLoading, let snapshot, snapshot.current == new.current { new.position = snapshot.position(at: now) }
        return new
    }

    // MARK: Artwork

    private func shareArtwork() {
        artworkTask?.cancel()
        isWaitingForArtwork = false
        guard let track = player.current else { return }
        isWaitingForArtwork = true
        let next = player.currentIndex.flatMap { player.queue.indices.contains($0 + 1) ? player.queue[$0 + 1].track : nil }

        artworkTask = Task {
            let cover = await Self.cover(for: track)
            var isShared = false
            var tiny: Data?
            if let cover {
                if let file = SharedContainer.artworkURL {
                    isShared = await ArtworkFile.shared.write(cover, for: track.id, to: file)
                } else {
                    tiny = SharedArtwork.tiny(cover)
                }
            }
            guard !Task.isCancelled else { return }
            if let tiny { tinyCover = tiny }
            isWaitingForArtwork = false
            if isShared || tiny != nil { refresh(redraw: true) }
            // Ready in the cache, so skipping shows the next cover at once.
            if let next { _ = await Self.cover(for: next) }
        }
    }

    static func cover(for track: Track) async -> UIImage? {
        guard let url = track.artworkURL else { return nil }
        guard url.scheme == "demo" else { return await ArtworkLoader.shared.image(for: url, side: 160) }
        let renderer = ImageRenderer(content: DemoCover(seed: url.lastPathComponent).frame(width: 160, height: 160))
        renderer.scale = 3
        return renderer.uiImage
    }

    // MARK: Live Activity

    private func updateActivity() {
        guard let snapshot, let item = snapshot.current, settings.liveActivities, authorization.areActivitiesEnabled else {
            if let id = activity?.id { enqueue { await Self.end([id]) } }
            activity = nil
            sentState = nil
            return
        }
        if !snapshot.isPlaying { wasSwipedAway = false }

        let state = ContentState(snapshot, item: item, lyricLine: lyricLine, cover: tinyCover)
        guard state != sentState else { return }
        sentState = state
        // Some slack, so the next song usually replaces a finished one before it looks stopped.
        let staleDate = snapshot.playingInterval?.upperBound.addingTimeInterval(5)

        switch activity?.activityState {
        case .dismissed:
            wasSwipedAway = snapshot.isPlaying
            activity = nil
        case .ended: activity = nil
        default: break
        }
        if let id = activity?.id {
            enqueue { await Self.update(id, to: state, staleDate: staleDate) }
        } else if snapshot.isPlaying, !wasSwipedAway, UIApplication.shared.applicationState == .active {
            activity = try? Activity.request(attributes: PlaybackActivityAttributes(), content: .init(state: state, staleDate: staleDate))
        }
        if activity != nil { loadLyrics() }
    }

    private var lyricLine: String? {
        guard activity != nil, lyricsTrackID == player.current?.id else { return nil }
        let time = player.livePosition(at: .now)
        let line = lyricLines.last { $0.start <= time && $0.role != .background }
        return line.flatMap { $0.text.isEmpty ? nil : $0.text }
    }

    private func loadLyrics() {
        guard let track = player.current, track.id != lyricsTrackID else { return }
        lyricsTrackID = track.id
        lyricLines = []
        lyricsTask?.cancel()
        lyricsTask = Task {
            guard let found = try? await lyrics.lyrics(for: track), found.sync != .none, !Task.isCancelled else { return }
            lyricLines = found.lines
            refresh()
        }
    }

    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let previous = activityWork
        activityWork = Task {
            await previous?.value
            await work()
        }
    }

    // By ID and off the main actor, because `Activity` itself is not `Sendable`.
    nonisolated private static func update(_ id: String, to state: ContentState, staleDate: Date?) async {
        for activity in Activity<PlaybackActivityAttributes>.activities where activity.id == id {
            await activity.update(ActivityContent(state: state, staleDate: staleDate))
        }
    }

    nonisolated private static func end(_ ids: [String]) async {
        for activity in Activity<PlaybackActivityAttributes>.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

/// Writes covers one at a time, off the main thread.
private actor ArtworkFile {
    static let shared = ArtworkFile()

    func write(_ cover: UIImage, for trackID: Track.ID, to file: URL) -> Bool {
        guard !Task.isCancelled else { return false }
        return (try? SharedArtwork(cover, for: trackID).write(to: file)) != nil
    }
}
