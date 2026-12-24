import ActivityKit
import Foundation

// Compiled into the app and the widget extension.

/// What widgets show. The app writes it; widgets only read it.
struct PlaybackSnapshot: Codable, Hashable, Sendable {
    struct Item: Codable, Hashable, Sendable {
        var id: String
        var title: String
        var artist: String
    }

    var current: Item?
    var upNext: [Item] = []
    var isPlaying = false
    var isLiked = false
    var duration: TimeInterval = 0
    /// Position at `updatedAt`; while playing, now = position + (now - updatedAt).
    var position: TimeInterval = 0
    var updatedAt = Date.now

    static let empty = PlaybackSnapshot()
}

/// Live Activity payload. Artwork travels through `SharedContainer`, never in here (4 KB limit).
struct PlaybackActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var trackID: String
        var title: String
        var artist: String
        var isPlaying: Bool
        var isLiked: Bool
        var duration: TimeInterval
        var position: TimeInterval
        var updatedAt: Date
        var lyricLine: String?
    }
}

/// The App Group folder both targets can reach.
enum SharedContainer {
    static let configuredGroupID = "group.in.clashprojects.lastwave"

    /// AltStore and SideStore rename App Groups when they re-sign and list the new names under `ALTAppGroups`.
    static var groupID: String {
        let renamed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String]
        return renamed?.first { $0.hasPrefix(configuredGroupID) } ?? configuredGroupID
    }

    /// Nil when the signer dropped the App Group entitlement; widgets then show their empty state.
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    static var artworkURL: URL? { url?.appending(path: "artwork.jpg") }
    private static var snapshotURL: URL? { url?.appending(path: "playback.json") }

    static func loadSnapshot() -> PlaybackSnapshot {
        guard let snapshotURL, let data = try? Data(contentsOf: snapshotURL) else { return .empty }
        return (try? JSONDecoder().decode(PlaybackSnapshot.self, from: data)) ?? .empty
    }

    static func save(_ snapshot: PlaybackSnapshot) throws {
        guard let snapshotURL else { return }
        try JSONEncoder().encode(snapshot).write(to: snapshotURL, options: .atomic)
    }
}
