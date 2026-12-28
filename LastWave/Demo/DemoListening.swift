import Foundation
import Observation

@MainActor
@Observable
final class DemoListens: ListenHistoryProviding {
    private(set) var localRevision = 0
    private var listens: [Listen] = DemoListens.year(until: .now)

    func add(_ listen: Listen) {
        listens.insert(listen, at: 0)
        localRevision += 1
    }

    func update(_ listen: Listen) {
        if let index = listens.firstIndex(where: { $0.id == listen.id }) { listens[index] = listen }
        localRevision += 1
    }

    func clearLocal() {
        listens = []
        localRevision += 1
    }

    func history(from source: StatsSource, since start: Date, refresh: Bool) async throws -> ListenHistory {
        ListenHistory(listens: listens.filter { $0.startedAt >= start })
    }

    /// The same plays every time: more in the evening, at weekends and of the first songs.
    private static func year(until now: Date) -> [Listen] {
        var state: UInt64 = 42
        func random(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let tracks = DemoContent.tracks
        let hours = [8, 9, 12, 17, 18, 19, 20, 20, 21, 21, 21, 22, 23]
        return (0..<365).flatMap { day -> [Listen] in
            guard random(8) > 0, let date = calendar.date(byAdding: .day, value: -day, to: today) else { return [] }
            return (0..<(4 + random(calendar.isDateInWeekend(date) ? 26 : 14))).compactMap { _ in
                let track = tracks[min(random(tracks.count), random(tracks.count))]
                let start = date.addingTimeInterval(TimeInterval(hours[random(hours.count)] * 3600 + random(3600)))
                return start < now ? Listen(track, startedAt: start, duration: track.duration ?? 200) : nil
            }
        }
        .sorted { $0.startedAt > $1.startedAt }
    }
}

@MainActor
@Observable
final class DemoScrobbler: Scrobbling {
    private(set) var accounts = [ScrobbleAccount(service: .lastFM, username: "miravale")]
    let waitingCount = 0

    func connectListenBrainz(token: String) async throws { accounts.append(ScrobbleAccount(service: .listenBrainz, username: "miravale")) }

    func startLastFM(apiKey: String, secret: String) async throws -> URL {
        guard let url = URL(string: "https://www.last.fm/api/auth/") else { throw LastWaveError.invalidInput("Bad address") }
        return url
    }

    func finishLastFM() async throws { accounts.append(ScrobbleAccount(service: .lastFM, username: "miravale")) }

    func setEnabled(_ service: ScrobbleService, _ enabled: Bool) {
        guard let index = accounts.firstIndex(where: { $0.service == service }) else { return }
        accounts[index].isEnabled = enabled
    }

    func disconnect(_ service: ScrobbleService) { accounts.removeAll { $0.service == service } }
    func nowPlaying(_ track: Track) {}
    func scrobble(_ listen: Listen) {}
}
