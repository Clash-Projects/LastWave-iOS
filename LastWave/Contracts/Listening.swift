import Foundation
import Observation

/// One play that counts: half of the song or four minutes of it, whichever comes first, and never a song under 30 seconds.
struct Listen: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var artist: String
    var album: String?
    var artworkURL: URL?
    /// Known for songs played in this app.
    var trackID: Track.ID?
    var startedAt: Date
    /// Length of the song in seconds; 0 when a service does not say.
    var duration: TimeInterval
    /// Unique seconds actually heard in this app; nil for service/old plays.
    var heardSeconds: TimeInterval?
}

extension Listen {
    init(_ track: Track, startedAt: Date, duration: TimeInterval, heardSeconds: TimeInterval? = nil, id: UUID = UUID()) {
        self.init(
            id: id, title: track.title, artist: track.artistLine, album: track.album?.title, artworkURL: track.artworkURL,
            trackID: track.id, startedAt: startedAt, duration: duration, heardSeconds: heardSeconds
        )
    }
}

enum ScrobbleService: String, CaseIterable, Codable, Identifiable, Sendable {
    case lastFM, listenBrainz
    var id: Self { self }

    var title: String {
        switch self {
        case .lastFM: "Last.fm"
        case .listenBrainz: "ListenBrainz"
        }
    }
}

/// What the UI may know about a connection. Keys and tokens stay in the Keychain.
struct ScrobbleAccount: Codable, Hashable, Identifiable, Sendable {
    var service: ScrobbleService
    var username: String
    /// Off keeps the account but sends nothing.
    var isEnabled = true
    /// Shown to the user, for example when the service no longer accepts the login.
    var problem: String?
    var id: ScrobbleService { service }
}

/// Where Stats gets its numbers. Sources are never added up: a play is in each of them.
enum StatsSource: Codable, Hashable, Sendable {
    case local
    case service(ScrobbleService)

    var title: String {
        switch self {
        case .local: "This Device"
        case .service(let service): service.title
        }
    }

    /// The user's choice while it is connected, else the service connected first, else this device.
    static func resolve(chosen: StatsSource?, accounts: [ScrobbleAccount]) -> StatsSource {
        switch chosen {
        case .local: .local
        case .service(let service) where accounts.contains { $0.service == service }: .service(service)
        default: accounts.first.map { .service($0.service) } ?? .local
        }
    }
}

struct ListenHistory: Sendable {
    /// Newest first.
    var listens: [Listen]
    /// False when the source had more than was fetched, so totals are "at least".
    var isComplete = true
    /// Set when the source could not be reached and this is what was saved last time.
    var savedAt: Date?
}

/// Implemented by `ListenStore`.
@MainActor
protocol ListenHistoryProviding: AnyObject, Observable {
    /// Goes up with every play on this device, so Stats knows when to read again.
    var localRevision: Int { get }
    func add(_ listen: Listen)
    /// Same play, final heard seconds. Stores dedupe by `id`, last write wins.
    func update(_ listen: Listen)
    func clearLocal()
    /// `refresh` asks the service again instead of using a recent answer.
    func history(from source: StatsSource, since start: Date, refresh: Bool) async throws -> ListenHistory
}

/// Implemented by `Scrobbler`.
@MainActor
protocol Scrobbling: AnyObject, Observable {
    /// In the order they were connected.
    var accounts: [ScrobbleAccount] { get }
    /// Plays that still have to be sent, for example because the phone was offline.
    var waitingCount: Int { get }

    func connectListenBrainz(token: String) async throws
    /// Returns the page where the user allows access. Call `finishLastFM` when they come back.
    func startLastFM(apiKey: String, secret: String) async throws -> URL
    func finishLastFM() async throws
    func setEnabled(_ service: ScrobbleService, _ enabled: Bool)
    func disconnect(_ service: ScrobbleService)

    func nowPlaying(_ track: Track)
    func scrobble(_ listen: Listen)
}

extension Listen {
    /// How much of a song must be heard before the play counts; nil when it is too short to count.
    static func threshold(for duration: TimeInterval) -> TimeInterval? {
        guard duration > 0 else { return 240 }
        return duration > 30 ? min(240, duration / 2) : nil
    }
}

extension ListenHistoryProviding {
    func update(_ listen: Listen) { add(listen) }
}

/// Told by the player.
@MainActor
protocol PlayObserving: AnyObject {
    func songStarted(_ track: Track)
    func songCounted(_ listen: Listen)
    /// The counted play ended; carries final unique heard seconds (local Stats only).
    func songFinished(_ listen: Listen)
}

extension PlayObserving {
    func songFinished(_ listen: Listen) {}
}
