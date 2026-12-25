import Foundation

/// Spotify's Canvas when an account is connected, else Apple Music's moving cover.
actor CanvasRepository: CanvasProviding {
    private struct Answer {
        var canvas: CanvasLoop?
        /// A miss can also mean that a service was down, and Apple's cover that Spotify was, so those don't count for long.
        var isFinal: Bool
        var hadSpotify: Bool
        var date = Date.now
    }

    private let spotify: @Sendable () async -> SpotifyClient?
    private let apple: AppleMotionArtwork
    private var answers: [Track.ID: Answer] = [:]

    init(
        spotify: @escaping @Sendable () async -> SpotifyClient?,
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 15, totalTimeout: 40),
        region: String? = Locale.current.region?.identifier
    ) {
        self.spotify = spotify
        apple = AppleMotionArtwork(fetch: fetch, region: region)
    }

    func canvas(for track: Track) async -> CanvasLoop? {
        guard track.podcast == nil else { return nil }
        let client = await spotify()
        if let answer = answers[track.id], answer.hadSpotify == (client != nil), answer.isFinal || answer.date.timeIntervalSinceNow > -600 {
            return answer.canvas
        }
        var canvas: CanvasLoop?
        if let client { canvas = try? await client.canvas(for: SongIdentity(track)) }
        if canvas == nil, !Task.isCancelled { canvas = try? await apple.canvas(for: track) }
        if Task.isCancelled { return canvas }
        if answers.count > 200 { answers = [:] }
        answers[track.id] = Answer(canvas: canvas, isFinal: canvas?.isTall ?? false || client == nil && canvas != nil, hadSpotify: client != nil)
        return canvas
    }
}
