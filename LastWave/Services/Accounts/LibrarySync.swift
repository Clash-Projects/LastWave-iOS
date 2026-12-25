import Foundation
import Observation

/// Two-way sync with the signed-in YouTube Music account. Runs only while the app is open, and by itself once an
/// account is connected.
///
/// Songs added or removed on one side follow on the other. A playlist deleted on one side stays on the other,
/// because a wrong guess there would cost the user the whole list. The order of songs is not synced.
@MainActor
@Observable
final class LibrarySync: LibrarySyncing {
    private struct Link: Codable {
        var remoteID: String
        /// The name both sides had last.
        var name: String
        var songs = SyncMerge.Memory()
        /// Deleted on YouTube Music.
        var isGone = false
    }

    private struct Memory: Codable {
        var liked = SyncMerge.Memory()
        var links: [UUID: Link] = [:]
        /// Playlists on YouTube Music that don't belong here: deleted here, or made by others.
        var ignored: Set<String> = []
        var lastSync: Date?
    }

    /// Seconds between two full syncs.
    static let pause: TimeInterval = 5 * 60
    private static let offKey = "youTubeSync.isOff"
    private static let accountKey = "youTubeSync.account"

    /// Nil while the sync is off.
    private var memory: Memory?
    private(set) var isRunning = false
    private(set) var problem: String?

    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let library: any LibraryStoring
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let settleTime: Duration
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// Asked for while another sync was running; true for a full one.
    @ObservationIgnored private var next: Bool?

    init(
        accounts: AccountStore, library: any LibraryStoring,
        file: URL = .applicationSupportDirectory.appending(path: "Sync/YouTube.json"), preferences: UserDefaults = .standard,
        settleTime: Duration = .seconds(5)
    ) {
        self.accounts = accounts
        self.library = library
        self.file = file
        self.preferences = preferences
        self.settleTime = settleTime
        memory = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) }
        // What was in step with one account says nothing about another.
        accounts.youTubeChanged = { [weak self] in
            self?.stop()
            self?.beginByDefault()
        }
        watchLibrary()
    }

    var isOn: Bool { memory != nil }
    var lastSync: Date? { memory?.lastSync }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        preferences.set(!on, forKey: Self.offKey)
        if on { begin() } else { stop() }
    }

    func refresh() {
        guard let memory else { return beginByDefault() }
        if !isRunning, memory.lastSync.map({ $0.timeIntervalSinceNow < -Self.pause }) ?? true { syncNow() }
    }

    func syncNow() { start(isFull: true) }

    private func begin() {
        preferences.set(accounts.account(for: .youTube)?.name, forKey: Self.accountKey)
        memory = Memory()
        save()
        syncNow()
    }

    private func stop() {
        running?.cancel()
        waiting?.cancel()
        problem = nil
        memory = nil
        try? FileManager.default.removeItem(at: file)
    }

    /// Not when the user turned it off, nor when the library here was in step with another account: the two would mix.
    private func beginByDefault() {
        guard !isOn, !preferences.bool(forKey: Self.offKey), let account = accounts.account(for: .youTube), !account.isExpired else { return }
        let last = preferences.string(forKey: Self.accountKey)
        if last == nil || last == account.name { begin() }
    }

    /// For tests: returns when nothing runs any more.
    func finish() async { while isRunning { await running?.value } }

    // MARK: Starting

    private func watchLibrary() {
        withObservationTracking {
            _ = library.liked
            _ = library.playlists
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.libraryChanged()
                self?.watchLibrary()
            }
        }
    }

    private func libraryChanged() {
        guard isOn else { return }
        waiting?.cancel()
        waiting = Task { [weak self, settleTime] in
            // Several changes in a row go out together.
            try? await Task.sleep(for: settleTime)
            if !Task.isCancelled { self?.start(isFull: false) }
        }
    }

    private func start(isFull: Bool) {
        guard isOn, accounts.account(for: .youTube)?.isExpired == false, let youTube = accounts.youTube else { return }
        if isRunning {
            next = isFull || next == true
            return
        }
        isRunning = true
        running = Task {
            do {
                try await accounts.noticingExpiry(.youTube) { try await self.sync(with: youTube, isFull: isFull) }
                problem = nil
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            isRunning = false
            let next = next
            self.next = nil
            if let next, problem == nil { start(isFull: next) }
        }
    }

    // MARK: Syncing

    private func sync(with youTube: YouTubeLibrary, isFull: Bool) async throws {
        try await syncLikes(with: youTube, isFull: isFull)
        let hasNewPlaylist = library.playlists.contains { memory?.links[$0.id] == nil }
        try await syncPlaylists(with: youTube, isFull: isFull || hasNewPlaylist)
        if isFull { try remember { $0.lastSync = .now } }
    }

    private func syncLikes(with youTube: YouTubeLibrary, isFull: Bool) async throws {
        guard let old = memory?.liked, isFull || Set(library.liked.map(\.id)) != old.all else { return }
        let remote = try await youTube.catalog.editablePlaylist(id: YouTubeLibrary.likedID)
        try Task.checkCancellation()
        let ids = Set(remote.entries.map(\.track.id))
        let merge = SyncMerge(local: library.liked.map(\.id), remote: ids, memory: old, isRemoteReliable: !remote.hasUnreadableRows)

        // Oldest first, so that the newest ends up on top there too.
        for id in merge.addThere.reversed() { try await skippingRefusals { try await youTube.setLiked(id, true) } }
        for id in merge.removeThere { try await skippingRefusals { try await youTube.setLiked(id, false) } }
        try remember { $0.liked = merge.memory }
        library.merge(LibraryBackup(liked: remote.entries.map(\.track).filter { merge.addHere.contains($0.id) }))
        for track in library.liked where merge.removeHere.contains(track.id) { library.setLiked(track, false) }
    }

    private func syncPlaylists(with youTube: YouTubeLibrary, isFull: Bool) async throws {
        try forgetDeletedPlaylists()
        let remote = isFull ? try await youTube.catalog.savedPlaylists() : []
        for playlist in library.playlists {
            try Task.checkCancellation()
            if let link = memory?.links[playlist.id] {
                let hasChanged = playlist.name != link.name || Set(playlist.tracks.map(\.id)) != link.songs.all
                guard !link.isGone, isFull || hasChanged else { continue }
                do {
                    try await sync(playlist.id, link, with: youTube)
                } catch where Self.isMissing(error) && isFull && !remote.contains(where: { $0.id == link.remoteID }) {
                    try remember { $0.links[playlist.id]?.isGone = true }
                }
            } else if isFull {
                try await connect(playlist, to: remote, with: youTube)
            }
        }

        for summary in remote where Self.canBeOwn(summary.id) && !isLinked(summary.id) && memory?.ignored.contains(summary.id) == false {
            let list = try await youTube.catalog.editablePlaylist(id: summary.id)
            guard list.isOwn else {
                try remember { $0.ignored.insert(summary.id) }
                continue
            }
            let tracks = MusicParser.unique(list.entries.map(\.track))
            try Task.checkCancellation()
            // Remembered in the same breath, or the next sync would take the new playlist for one made here.
            let made = library.createPlaylist(named: list.title, tracks: tracks)
            let link = Link(remoteID: summary.id, name: list.title, songs: .init(known: Set(tracks.map(\.id))))
            try remember { $0.links[made.id] = link }
        }
    }

    private func forgetDeletedPlaylists() throws {
        let ids = Set(library.playlists.map(\.id))
        try remember { memory in
            for (id, link) in memory.links where !ids.contains(id) {
                memory.ignored.insert(link.remoteID)
                memory.links[id] = nil
            }
        }
    }

    /// Finds or makes the playlist on YouTube Music that belongs to a new one here.
    private func connect(_ playlist: UserPlaylist, to remote: [PlaylistSummary], with youTube: YouTubeLibrary) async throws {
        for summary in remote where summary.title == playlist.name && Self.canBeOwn(summary.id) && !isLinked(summary.id) {
            guard try await youTube.catalog.editablePlaylist(id: summary.id).isOwn else { continue }
            let link = Link(remoteID: summary.id, name: playlist.name)
            try remember {
                $0.ignored.remove(summary.id)
                $0.links[playlist.id] = link
            }
            return try await sync(playlist.id, link, with: youTube)
        }
        let id = try await youTube.createPlaylist(named: playlist.name)
        var link = Link(remoteID: id, name: playlist.name)
        try remember { $0.links[playlist.id] = link }
        // Not read back first: a new playlist can take a moment to show up.
        let songs = MusicParser.uniqueValues(playlist.tracks.map(\.id))
        try await add(songs, to: id, with: youTube)
        link.songs.sent = Set(songs)
        try remember { $0.links[playlist.id] = link }
    }

    private func sync(_ id: UserPlaylist.ID, _ link: Link, with youTube: YouTubeLibrary) async throws {
        let remote = try await youTube.catalog.editablePlaylist(id: link.remoteID)
        try Task.checkCancellation()
        guard let playlist = library.playlists.first(where: { $0.id == id }) else { return }
        var link = link
        let merge = SyncMerge(
            local: playlist.tracks.map(\.id), remote: Set(remote.entries.map(\.track.id)), memory: link.songs,
            isRemoteReliable: !remote.hasUnreadableRows
        )
        try await add(merge.addThere, to: link.remoteID, with: youTube)
        let removed = remote.entries.filter { merge.removeThere.contains($0.track.id) }
        if !removed.isEmpty { try await youTube.remove(removed, from: link.remoteID) }

        let isRenamedHere = playlist.name != link.name
        if isRenamedHere { try await youTube.rename(link.remoteID, to: playlist.name) }
        let newName = !isRenamedHere && remote.title != link.name ? remote.title : nil
        link.name = newName ?? playlist.name
        link.songs = merge.memory
        try remember { $0.links[id] = link }

        if let newName { library.renamePlaylist(id, to: newName) }
        let added = MusicParser.unique(remote.entries.map(\.track).filter { merge.addHere.contains($0.id) })
        if !added.isEmpty { library.add(added, to: id) }
        if !merge.removeHere.isEmpty, let now = library.playlists.first(where: { $0.id == id }) {
            let places = now.tracks.indices.filter { merge.removeHere.contains(now.tracks[$0].id) }
            if !places.isEmpty { library.removeTracks(at: IndexSet(places), from: id) }
        }
    }

    private func add(_ songs: [Track.ID], to playlist: String, with youTube: YouTubeLibrary) async throws {
        for start in stride(from: 0, to: songs.count, by: 50) {
            let part = Array(songs[start..<min(start + 50, songs.count)])
            do {
                try await youTube.add(part, to: playlist)
            } catch where Self.isRefusal(error) {
                // One song that is no longer there spoils the whole part.
                for id in part { try await skippingRefusals { try await youTube.add([id], to: playlist) } }
            }
        }
    }

    // MARK: Details

    /// A song YouTube Music doesn't take must not stop all the others.
    private func skippingRefusals(_ work: () async throws -> Void) async throws {
        try Task.checkCancellation()
        do { try await work() } catch where Self.isRefusal(error) {}
    }

    private static func isRefusal(_ error: any Error) -> Bool {
        guard case LastWaveError.http(let status) = error else { return false }
        return status == 400 || status == 404
    }

    private static func isMissing(_ error: any Error) -> Bool {
        if case LastWaveError.notFound = error { return true }
        return isRefusal(error)
    }

    /// Mixes, albums and charts have other marks.
    private static func canBeOwn(_ id: String) -> Bool { id.hasPrefix("PL") }

    private func isLinked(_ remoteID: String) -> Bool { memory?.links.values.contains { $0.remoteID == remoteID } == true }

    /// Throws when the sync was switched off meanwhile.
    private func remember(_ change: (inout Memory) -> Void) throws {
        try Task.checkCancellation()
        guard var new = memory else { throw CancellationError() }
        change(&new)
        memory = new
        save()
    }

    private func save() {
        guard let memory, let data = try? JSONEncoder().encode(memory) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
