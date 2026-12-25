import Foundation
import Observation

@MainActor
@Observable
final class PodcastStore: PodcastStoring {
    private struct Saved: Codable {
        var followed: [PodcastShow] = []
        var progress: [Track.ID: EpisodeProgress] = [:]
    }

    private static let mostEpisodes = 500
    /// Less than this is only a look inside.
    private static let shortest: TimeInterval = 10

    private var saved: Saved
    private let file: URL

    var followed: [PodcastShow] { saved.followed }
    var progress: [Track.ID: EpisodeProgress] { saved.progress }

    init(file: URL = .applicationSupportDirectory.appending(path: "Podcasts.json")) {
        self.file = file
        saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    func setFollowed(_ show: PodcastShow, _ followed: Bool) {
        saved.followed.removeAll { $0.id == show.id }
        if followed { saved.followed.insert(show, at: 0) }
        write()
    }

    func record(_ position: TimeInterval, of duration: TimeInterval, in track: Track) {
        guard track.podcast != nil, position >= Self.shortest else { return }
        saved.progress[track.id] = EpisodeProgress(track: track, position: position, duration: duration, date: .now)
        if saved.progress.count > Self.mostEpisodes, let oldest = saved.progress.min(by: { $0.value.date < $1.value.date }) {
            saved.progress[oldest.key] = nil
        }
        write()
    }

    private func write() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
    }
}
