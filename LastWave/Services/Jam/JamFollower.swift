import Foundation

/// Keeps the player where the room is, and notices what the listener does to it.
@MainActor
final class JamFollower {
    /// What the room plays, and where it was at `date`.
    struct Place: Equatable {
        var song: JamSong
        var position: TimeInterval
        var isPlaying: Bool
        var date: Date

        func position(at now: Date) -> TimeInterval { position + (isPlaying ? max(0, now.timeIntervalSince(date)) : 0) }
    }

    enum Change: Equatable {
        case play(TimeInterval), pause(TimeInterval), seek(TimeInterval)
        case song(JamSong, position: TimeInterval, isPlaying: Bool)
    }

    private struct Snapshot {
        var track: Track?
        var isPlaying: Bool
        var position: TimeInterval
        var duration: TimeInterval
        var date: Date
    }

    private static let smallestDrift: TimeInterval = 1.5
    /// Stations correct listeners all the time, so they do it less strictly.
    private static let stationDrift: TimeInterval = 4
    /// Songs that change this close to their end were not skipped. Longer than any crossfade.
    private static let ending: TimeInterval = 15

    private let player: any PlayerControlling
    private let finder: SongFinder
    private(set) var place: Place?
    private var last: Snapshot?
    /// A song takes a while to load, and the room doesn't wait.
    private var isBehind = false
    private var search: Task<Void, Never>?

    init(player: any PlayerControlling, catalog: any MusicCatalog) {
        self.player = player
        finder = SongFinder(catalog: catalog)
    }

    /// Before the first word from a room.
    func reset() {
        search?.cancel()
        place = nil
        last = nil
        isBehind = false
    }

    // MARK: From the room

    /// `keepsQueue` for the host, whose own songs go on afterwards.
    func follow(_ new: Place?, keepsQueue: Bool, now: Date = .now) {
        place = new
        guard let new else { return }
        search?.cancel()
        if !new.isPlaying { isBehind = false }
        if let current = player.current, Self.isSame(current, new.song) {
            let target = new.position(at: now)
            if abs(player.livePosition(at: now) - target) > Self.smallestDrift { player.seek(to: target) }
            if new.isPlaying != player.looksPlaying { new.isPlaying ? player.resume() : player.pause() }
        } else if let track = Self.track(new.song) {
            begin(track, at: new, keepsQueue: keepsQueue, now: now)
        } else {
            // Rooms may play songs that came from somewhere else than YouTube.
            let row = ImportedRow(title: new.song.title, artist: new.song.artist, album: new.song.album, duration: new.song.duration)
            search = Task { [finder] in
                guard let track = try? await finder.find(row), !Task.isCancelled, let place, place.song == new.song else { return }
                begin(track, at: place, keepsQueue: keepsQueue, now: .now)
                last = snapshot(at: .now)
            }
        }
        last = snapshot(at: now)
    }

    /// The room heard what this listener did.
    func confirm(_ new: Place) { place = new }

    private func begin(_ track: Track, at place: Place, keepsQueue: Bool, now: Date) {
        if keepsQueue, player.current != nil {
            player.playNext([track])
            player.next()
        } else {
            player.play([track], startingAt: 0)
        }
        let position = place.position(at: now)
        if position > 1 { player.seek(to: position) }
        if !place.isPlaying { player.pause() }
        isBehind = place.isPlaying
    }

    // MARK: From the listener

    /// Call about twice a second. Returns what the room has to know.
    func changes(in room: JamRoom, now: Date = .now) -> [Change] {
        defer { last = snapshot(at: now) }
        if case .failed = player.state { return [] }
        // Paused while loading: starting again is the listener's doing and has to be told.
        if !player.looksPlaying { isBehind = false }
        if isBehind, player.state == .playing {
            isBehind = false
            catchUp(Self.smallestDrift, now: now)
            return []
        }
        guard room.canControl else {
            if room.isStation { holdOn(now: now) }
            return []
        }
        let current = snapshot(at: now)
        guard let track = current.track else { return [] }
        let song = Change.song(Self.song(track), position: current.position, isPlaying: current.isPlaying)
        guard let last else {
            // The host brings along what is playing.
            return room.isMainHost && place == nil && current.isPlaying ? [song] : []
        }
        // All players reach the end of a song by themselves. Only the host's says what comes next.
        let hasEnded = last.isPlaying && last.duration > 0 && last.duration - last.position < Self.ending
        if track.id != last.track?.id { return hasEnded && !room.isMainHost ? [] : [song] }
        if current.isPlaying != last.isPlaying {
            if hasEnded, !current.isPlaying, current.position < 1 { return [] }
            // An empty room has nothing to go on with.
            return [current.isPlaying ? place == nil ? song : .play(current.position) : .pause(current.position)]
        }
        let moved = current.position - last.position
        let passed = now.timeIntervalSince(last.date) * Double(player.rate)
        return moved < -1 || moved > passed + 2 ? [.seek(current.position)] : []
    }

    private func catchUp(_ drift: TimeInterval, now: Date) {
        guard let place, let current = player.current, Self.isSame(current, place.song) else { return }
        let target = place.position(at: now)
        if player.duration <= 0 || target < player.duration - 1, abs(player.livePosition(at: now) - target) > drift { player.seek(to: target) }
    }

    /// Listeners of a station can't pause, seek or skip: whatever their player does is undone.
    private func holdOn(now: Date) {
        guard let place, player.state != .loading else { return }
        // Done with a song a moment before the station is.
        if let length = place.song.duration ?? player.current?.duration, place.position(at: now) > length - 1 { return }
        if let current = player.current, Self.isSame(current, place.song), place.isPlaying == player.looksPlaying {
            if place.isPlaying { catchUp(Self.stationDrift, now: now) }
        } else {
            follow(place, keepsQueue: false, now: now)
        }
    }

    private func snapshot(at now: Date) -> Snapshot {
        Snapshot(
            track: player.current, isPlaying: player.looksPlaying, position: player.livePosition(at: now), duration: player.duration, date: now
        )
    }

    // MARK: Songs

    static func song(_ track: Track) -> JamSong {
        JamSong(
            id: track.id, title: track.title, artist: track.artistLine, album: track.album?.title, artworkURL: track.artworkURL, duration: track.duration
        )
    }

    private static func track(_ song: JamSong) -> Track? {
        guard song.id.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil else { return nil }
        return Track(
            id: song.id, title: song.title, artists: [ArtistRef(name: song.artist)], album: song.album.map { AlbumRef(title: $0) },
            duration: song.duration, artworkURL: song.artworkURL
        )
    }

    private static func isSame(_ track: Track, _ song: JamSong) -> Bool {
        if track.id == song.id { return true }
        guard track.title.caseInsensitiveCompare(song.title) == .orderedSame else { return false }
        return song.artist.isEmpty || track.artistLine.caseInsensitiveCompare(song.artist) == .orderedSame
    }
}
