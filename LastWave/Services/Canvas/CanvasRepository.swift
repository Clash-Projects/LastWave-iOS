import Foundation

/// Spotify's Canvas when an account is connected, else Apple Music's moving cover.
actor CanvasRepository: CanvasProviding {
    private struct Answer {
        var canvas: CanvasLoop?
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
        // A miss can also mean that a service was down, so it doesn't count for long.
        if let answer = answers[track.id], answer.canvas != nil || answer.date.timeIntervalSinceNow > -600 { return answer.canvas }
        var canvas: CanvasLoop?
        if let client = await spotify() { canvas = try? await client.canvas(for: SongIdentity(track)) }
        if canvas == nil, !Task.isCancelled { canvas = try? await apple.canvas(for: track) }
        if Task.isCancelled { return canvas }
        if answers.count > 200 { answers = [:] }
        answers[track.id] = Answer(canvas: canvas)
        return canvas
    }
}
