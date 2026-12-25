import Foundation
import Observation

/// The better covers found so far. Kept between launches, since looking them up takes a moment.
@MainActor
@Observable
final class CoverStore {
    private(set) var found: [Track.ID: URL] = [:]

    @ObservationIgnored private let finder: CoverFinder
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var searches: [Track.ID: Task<URL?, Never>] = [:]
    /// Songs nobody has a better cover for.
    @ObservationIgnored private var unknown: Set<Track.ID> = []
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(finder: CoverFinder, file: URL = .cachesDirectory.appending(path: "covers.json")) {
        self.finder = finder
        self.file = file
        found = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Track.ID: URL].self, from: $0) } ?? [:]
    }

    /// The square cover that stands in for a video's frame. Any other picture stays.
    func square(for url: URL?, of id: Track.ID? = nil) -> URL? {
        guard let url, let shown = Self.video(in: url) else { return url }
        return id.flatMap { found[$0] } ?? found[shown] ?? url
    }

    /// For rows of a list: looks a video's cover up, unless the row is gone again in a moment. Few at a time, as Apple allows only so many.
    func lookUp(_ track: Track) async {
        guard found[track.id] == nil, track.podcast == nil, let url = track.artworkURL, Self.video(in: url) != nil else { return }
        repeat {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        } while searches.count >= 3
        _ = await cover(for: track)
    }

    func cover(for track: Track) async -> URL? {
        if let known = found[track.id] { return known }
        guard !unknown.contains(track.id) else { return nil }
        if let search = searches[track.id] { return await search.value }
        // A task of its own: the row that asked may scroll away while others wait for the same cover.
        let search = Task<URL?, Never> {
            defer { searches[track.id] = nil }
            // After an error the song may be asked for again.
            guard let answer = try? await finder.cover(for: track) else { return nil }
            switch answer {
            case .found(let url):
                found[track.id] = url
                save()
                return url
            case .unknown:
                unknown.insert(track.id)
                return nil
            }
        }
        searches[track.id] = search
        return await search.value
    }

    /// The video whose frame this picture is.
    private static func video(in url: URL) -> Track.ID? {
        guard url.host() == "i.ytimg.com" else { return nil }
        let parts = url.pathComponents
        return parts.count > 3 && parts[1].hasPrefix("vi") ? parts[2] : nil
    }

    /// Waits a moment, so a list full of covers is written once.
    private func save() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            // shortcut: drops any songs beyond 5,000, not the oldest; keep dates if that ever shows.
            if found.count > 5_000 { found = Dictionary(uniqueKeysWithValues: found.prefix(4_000).map { ($0.key, $0.value) }) }
            try? JSONEncoder().encode(found).write(to: file, options: .atomic)
        }
    }
}
