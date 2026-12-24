import Foundation

/// Hands every play that counts to Stats and to the scrobbling services.
@MainActor
final class PlayReporter: PlayObserving {
    private let listens: any ListenHistoryProviding
    private let scrobbler: any Scrobbling

    init(listens: any ListenHistoryProviding, scrobbler: any Scrobbling) {
        self.listens = listens
        self.scrobbler = scrobbler
    }

    func songStarted(_ track: Track) { scrobbler.nowPlaying(track) }

    func songCounted(_ listen: Listen) {
        listens.add(listen)
        scrobbler.scrobble(listen)
    }
}
