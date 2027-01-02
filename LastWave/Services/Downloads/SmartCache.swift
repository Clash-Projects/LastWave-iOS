import Foundation

/// Keeps the songs played most (then most recently) downloaded, inside a size cap.
/// Refresh is cheap and idempotent: already-downloaded songs are left alone, and
/// pruning only removes the oldest downloads outside the protected set.
@MainActor
enum SmartCache {
    /// How many songs the cache tries to keep ready offline.
    static let keepCount = 25

    /// Most played first; ties go to the most recent play. Liked songs fill any gaps.
    static func favourites(history: [HistoryEntry], liked: [Track]) -> [Track] {
        var plays: [Track.ID: Int] = [:]
        var latest: [Track.ID: Date] = [:]
        var tracks: [Track.ID: Track] = [:]
        for entry in history {
            plays[entry.track.id, default: 0] += 1
            if latest[entry.track.id].map({ entry.playedAt > $0 }) ?? true {
                latest[entry.track.id] = entry.playedAt
                tracks[entry.track.id] = entry.track
            }
        }
        let ranked = tracks.values.sorted {
            (plays[$0.id] ?? 0, latest[$0.id] ?? .distantPast) > (plays[$1.id] ?? 0, latest[$1.id] ?? .distantPast)
        }
        var result: [Track] = []
        var seen = Set<Track.ID>()
        for track in ranked + liked where seen.insert(track.id).inserted {
            result.append(track)
            if result.count == keepCount { break }
        }
        return result
    }

    static func refresh(services: AppServices) {
        guard services.settings.smartCacheEnabled else { return }
        let keep = favourites(history: services.library.history, liked: services.library.liked)
        let missing = keep.filter { services.downloads.state(for: $0.id) == nil }
        if !missing.isEmpty { services.downloads.download(missing) }
        let cap = Int64(services.settings.smartCacheCapMB) * 1_000_000
        services.downloads.prune(toCapBytes: cap, keeping: Set(keep.map(\.id)))
    }
}
