import Foundation
import Observation

// UI reads these through existentials. Every implementation is an `@Observable` class.

enum PlaybackState: Hashable, Sendable {
    case idle, loading, playing, paused
    case failed(String)
}

enum RepeatMode: String, Codable, CaseIterable, Sendable { case off, all, one }

/// Where the current song's stream was forced to come from, when the
/// listener overrode the automatic addon-then-YouTube ladder for it.
enum QualitySource: Hashable, Sendable {
    case automatic
    /// Re-resolved through an addon at lossless-or-better.
    case addonLossless
    /// Re-resolved from YouTube, the original provider.
    case youTube
}

enum SleepTimer: Hashable, Sendable {
    case at(Date)
    case endOfTrack
}

struct QueueEntry: Codable, Hashable, Identifiable, Sendable {
    /// Unique per queue slot, since one song can be queued twice.
    var id = UUID()
    var track: Track
    /// Added by autoplay rather than by the user.
    var isFromAutoplay = false
}

/// Implemented by `PlayerEngine`.
@MainActor
protocol PlayerControlling: AnyObject, Observable {
    var state: PlaybackState { get }
    /// In play order, including already played entries.
    var queue: [QueueEntry] { get }
    var currentIndex: Int? { get }
    var duration: TimeInterval { get }
    /// Refreshed about twice a second; use `livePosition(at:)` for animation.
    var position: TimeInterval { get }
    var isShuffled: Bool { get }
    var repeatMode: RepeatMode { get }
    var rate: Float { get }
    var sleepTimer: SleepTimer? { get }
    var streamQuality: StreamQuality? { get }
    var streamProvider: String? { get }
    /// A manual quality override for the current song, if one is in force.
    var qualitySource: QualitySource { get }
    /// True while an upgrade/restore re-resolve is in flight.
    var isSwitchingQuality: Bool { get }
    /// Why the last quality switch failed, for an alert; nil when it worked.
    var qualityMessage: String? { get }
    /// The mix that is running, or else the last one.
    var lastMix: MixStatus? { get }
    /// Shown in the queue when Smart Arrange has ordered what is coming next.
    var smartArrangeNote: String? { get }
    /// False while others choose the music, whatever the setting says.
    var allowsAutoplay: Bool { get set }
    /// True in a room: iOS must not freeze the app in the background between two songs.
    var staysAwake: Bool { get set }

    /// Frame-accurate position, for word-synced lyrics.
    func livePosition(at date: Date) -> TimeInterval

    func play(_ tracks: [Track], startingAt index: Int)
    func resume()
    func pause()
    func next()
    /// Restarts the song when more than three seconds in.
    func previous()
    func seek(to position: TimeInterval)
    func jump(to entryID: QueueEntry.ID)

    func playNext(_ tracks: [Track])
    func append(_ tracks: [Track])
    func removeFromQueue(_ entryID: QueueEntry.ID)
    /// Same semantics as `Array.move(fromOffsets:toOffset:)` on `queue`.
    func moveQueue(fromOffsets source: IndexSet, toOffset destination: Int)

    func setShuffled(_ on: Bool)
    func setRepeatMode(_ mode: RepeatMode)
    func setRate(_ rate: Float)
    func setSleepTimer(_ timer: SleepTimer?)

    /// Re-resolves the current song through an addon at lossless-or-better,
    /// keeping the queue and the playback position. The current stream keeps
    /// playing until the better one is ready; on failure it is left alone.
    func upgradeToLossless()
    /// Re-resolves the current song from YouTube, keeping queue and position.
    func restoreYouTubeQuality()
    func clearQualityMessage()
    /// Seeks to the estimated best part (loudest sustained stretch).
    func jumpToBestPart() async -> Bool
}

extension PlayerControlling {
    var qualitySource: QualitySource { .automatic }
    var isSwitchingQuality: Bool { false }
    var qualityMessage: String? { nil }
    func upgradeToLossless() {}
    func restoreYouTubeQuality() {}
    func clearQualityMessage() {}
    func jumpToBestPart() async -> Bool { false }

    var current: Track? { currentEntry?.track }
    var currentEntry: QueueEntry? {
        guard let currentIndex, queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }
    var isPlaying: Bool { state == .playing }
    func togglePlayPause() { state == .playing || state == .loading ? pause() : resume() }
}

struct UserPlaylist: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var tracks: [Track]
    var modifiedAt: Date
}

struct HistoryEntry: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var track: Track
    var playedAt: Date
}

/// Implemented by `LibraryStore`.
@MainActor
protocol LibraryStoring: AnyObject, Observable {
    /// Newest first, as are all lists here.
    var liked: [Track] { get }
    var playlists: [UserPlaylist] { get }
    var savedAlbums: [AlbumSummary] { get }
    var savedArtists: [ArtistSummary] { get }
    var history: [HistoryEntry] { get }
    var recentSearches: [String] { get }

    func isLiked(_ trackID: Track.ID) -> Bool
    func setLiked(_ track: Track, _ liked: Bool)
    func isSaved(_ item: CatalogItem) -> Bool
    /// Albums and artists only; other kinds are ignored.
    func setSaved(_ item: CatalogItem, _ saved: Bool)

    @discardableResult
    func createPlaylist(named name: String, tracks: [Track]) -> UserPlaylist
    func renamePlaylist(_ id: UserPlaylist.ID, to name: String)
    func deletePlaylist(_ id: UserPlaylist.ID)
    func add(_ tracks: [Track], to id: UserPlaylist.ID)
    func removeTracks(at offsets: IndexSet, from id: UserPlaylist.ID)
    func moveTracks(in id: UserPlaylist.ID, fromOffsets source: IndexSet, toOffset destination: Int)

    /// Adds what is not here yet, on top of the lists. Never removes anything.
    func merge(_ backup: LibraryBackup)

    func recordPlay(_ track: Track)
    func clearHistory()
    func recordSearch(_ query: String)
    func clearRecentSearches()
}

struct DownloadItem: Hashable, Identifiable, Sendable {
    enum State: Hashable, Sendable {
        case queued
        case downloading(Double)
        case done(bytes: Int64)
        case failed(String)
    }

    var track: Track
    var state: State
    var quality: StreamQuality?
    var id: Track.ID { track.id }
}

/// Implemented by `DownloadManager`.
@MainActor
protocol DownloadManaging: AnyObject, Observable {
    var items: [DownloadItem] { get }
    var totalBytes: Int64 { get }
    func state(for trackID: Track.ID) -> DownloadItem.State?
    func download(_ tracks: [Track])
    /// Cancels a running download, or deletes a finished one.
    func remove(_ trackID: Track.ID)
    func removeAll()
    func localStream(for trackID: Track.ID) -> AudioStream?
    /// The downloaded file on disk, for sharing or export.
    func fileURL(for trackID: Track.ID) -> URL?
    /// Deletes oldest finished downloads (never `keeping`) until the total fits the cap.
    func prune(toCapBytes cap: Int64, keeping: Set<Track.ID>)
}

extension DownloadManaging {
    func fileURL(for trackID: Track.ID) -> URL? { nil }
    func prune(toCapBytes cap: Int64, keeping: Set<Track.ID>) {}
}

struct InstalledAddon: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var version: String
    /// Often holds a personal token: keep it in the Keychain and never show or log it whole.
    var baseURL: URL
    var isEnabled: Bool

    var host: String { baseURL.host() ?? "Addon" }
}

/// The last health check of one addon: how long the manifest took and what it said.
struct AddonCheck: Hashable, Sendable {
    var latencyMilliseconds: Int?
    var checkedAt: Date
    var detail: String
}

enum AddonHealth: Hashable, Sendable {
    case unknown, checking
    case ok(String)
    case failed(String)
}

/// Implemented by `AddonStore`.
@MainActor
protocol AddonManaging: AnyObject, Observable {
    /// In priority order.
    var addons: [InstalledAddon] { get }
    func health(of id: InstalledAddon.ID) -> AddonHealth
    /// Accepts any address a person might paste, with or without `/manifest.json`.
    @discardableResult
    func install(from address: String) async throws -> InstalledAddon
    func remove(_ id: InstalledAddon.ID)
    func setEnabled(_ id: InstalledAddon.ID, _ enabled: Bool)
    func move(fromOffsets source: IndexSet, toOffset destination: Int)
    func checkHealth(of id: InstalledAddon.ID) async
    func lastCheck(of id: InstalledAddon.ID) -> AddonCheck?
}

extension AddonManaging {
    func lastCheck(of id: InstalledAddon.ID) -> AddonCheck? { nil }
}
