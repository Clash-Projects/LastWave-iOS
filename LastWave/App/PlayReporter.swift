import Foundation

/// Hands every play that counts to Stats and to the scrobbling services, and to YouTube Music's history.
@MainActor
final class PlayReporter: PlayObserving {
    private let listens: any ListenHistoryProviding
    private let scrobbler: any Scrobbling
    private let history: any HistorySyncing

    init(listens: any ListenHistoryProviding, scrobbler: any Scrobbling, history: any HistorySyncing) {
        self.listens = listens
        self.scrobbler = scrobbler
        self.history = history
    }

    func songStarted(_ track: Track) { scrobbler.nowPlaying(track) }

    func songCounted(_ listen: Listen) {
        listens.add(listen)
        scrobbler.scrobble(listen)
        history.report(listen)
    }

    func songFinished(_ listen: Listen) {
        // Final heard seconds for local Stats; scrobbles already went out at the threshold.
        listens.update(listen)
    }
}
