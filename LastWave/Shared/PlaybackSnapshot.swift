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

/// Live Activity payload, 4 KB at most.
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
        /// A tiny cover, only when the signer dropped the App Group that `SharedArtwork` travels through.
        var cover: Data?
    }
}

/// The App Group folder both targets can reach.
enum SharedContainer {
    static let configuredGroupID = "group.in.clashprojects.lastwave"

    /// Nil when the signer dropped the App Group entitlement; widgets then say so.
    static let url: URL? = groupIDs.lazy.compactMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }.first

    /// Sideloading tools sign with an App Group of their own, so its name is looked up. The widget goes by the profile
    /// of the app around it, so that both sides pick the same one.
    private static var groupIDs: [String] {
        let own = Bundle.main.bundleURL
        let app = own.pathExtension == "appex" ? own.deletingLastPathComponent().deletingLastPathComponent() : own
        let profile = [app, own].lazy.compactMap { try? Data(contentsOf: $0.appending(path: "embedded.mobileprovision")) }.first
        // Where AltStore and SideStore list the new names.
        let renamed = Bundle(url: app)?.object(forInfoDictionaryKey: "ALTAppGroups") as? [String]
        return groupIDs(renamed: renamed ?? [], profile: profile)
    }

    /// Names made from ours come first: a shared certificate can also carry groups of other apps.
    static func groupIDs(renamed: [String], profile: Data?) -> [String] {
        let names = renamed + groups(in: profile ?? Data()) + [configuredGroupID]
        return names.filter { $0.hasPrefix(configuredGroupID) } + names.filter { !$0.hasPrefix(configuredGroupID) }
    }

    /// A profile is a signed envelope with a property list in the middle.
    private static func groups(in profile: Data) -> [String] {
        guard let start = profile.range(of: Data("<?xml".utf8))?.lowerBound,
              let end = profile.range(of: Data("</plist>".utf8), in: start..<profile.endIndex)?.upperBound,
              let list = try? PropertyListSerialization.propertyList(from: profile[start..<end], format: nil) as? [String: Any],
              let entitlements = list["Entitlements"] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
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
