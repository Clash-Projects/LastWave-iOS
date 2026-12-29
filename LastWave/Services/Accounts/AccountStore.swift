import Foundation
import Observation

/// The logins to YouTube Music and Spotify. The cookies live in the Keychain only.
@MainActor
@Observable
final class AccountStore: AccountManaging {
    private struct Saved: Codable {
        var accounts: [MusicAccount] = []
        var youTube: YouTubeSession?
        /// Spotify's `sp_dc` cookie.
        var spotify: String?

        mutating func set(_ account: MusicAccount) {
            if let index = accounts.firstIndex(where: { $0.service == account.service }) {
                accounts[index] = account
            } else {
                accounts.append(account)
            }
        }
    }

    private var saved = Saved()

    /// The YouTube session for code that runs elsewhere, such as the Home page.
    @ObservationIgnored let session = SessionBox()
    /// Runs when another YouTube account or channel takes over, or none.
    @ObservationIgnored var youTubeChanged: (() -> Void)?
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var spotify: SpotifyClient?
    @ObservationIgnored private let storage: SecretStorage
    @ObservationIgnored private let tube: InnerTube
    @ObservationIgnored private let makeSpotify: (String) -> SpotifyClient

    init(
        storage: SecretStorage = .keychain(service: "in.clashprojects.lastwave.accounts"),
        tube: InnerTube = .shared,
        makeSpotify: @escaping (String) -> SpotifyClient = { SpotifyClient(cookie: $0) }
    ) {
        self.storage = storage
        self.tube = tube
        self.makeSpotify = makeSpotify
        load()
    }

    var accounts: [MusicAccount] { saved.accounts }

    var youTube: YouTubeLibrary? {
        load()
        return saved.youTube.map { YouTubeLibrary(session: $0, tube: tube) }
    }

    // MARK: Signing in

    func connect(_ service: MusicService, cookies text: String) async throws {
        let cookies = CookieText.parse(text)
        let old = account(for: service)
        switch service {
        case .youTube:
            guard let session = YouTubeSession(cookies: cookies) else {
                throw LastWaveError.invalidInput("These cookies are not from a signed-in YouTube Music page.")
            }
            let (signedIn, account) = try await signIn(session, replacing: old)
            try Task.checkCancellation()
            try save {
                $0.youTube = signedIn
                $0.set(account)
            }
            if old?.name != account.name { youTubeChanged?() }
        case .spotify:
            let bare = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let isBare = bare.count >= 40 && bare.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }
            guard let cookie = cookies["sp_dc"] ?? (isBare ? bare : nil) else {
                throw LastWaveError.invalidInput("The sp_dc cookie is missing. Copy its value from a signed-in Spotify page.")
            }
            let client = makeSpotify(cookie)
            let account: MusicAccount
            do {
                account = try await client.account()
            } catch LastWaveError.http(status: 401) {
                throw LastWaveError.invalidInput("Spotify doesn't accept this login. Sign in again and use the new cookie.")
            }
            try Task.checkCancellation()
            try save {
                $0.spotify = cookie
                $0.set(account)
            }
            spotify = client
        }
    }

    private func signIn(_ session: YouTubeSession, replacing old: MusicAccount?) async throws -> (YouTubeSession, MusicAccount) {
        // Signing in again should lead back to the channel that was in use.
        if let old, let last = saved.youTube, last.pageID != nil || last.userIndex != 0 {
            var same = session
            same.pageID = last.pageID
            same.userIndex = last.userIndex
            if let account = try? await YouTubeLibrary(session: same, tube: tube).account(), account.name == old.name { return (same, account) }
        }
        do {
            return (session, try await YouTubeLibrary(session: session, tube: tube).account())
        } catch LastWaveError.http(status: 401) {
            throw LastWaveError.invalidInput("YouTube Music doesn't accept this login. Sign in again and use the new cookies.")
        }
    }

    func disconnect(_ service: MusicService) {
        do {
            try save {
                $0.accounts.removeAll { $0.service == service }
                if service == .youTube { $0.youTube = nil } else { $0.spotify = nil }
            }
        } catch {
            return
        }
        if service == .youTube { youTubeChanged?() } else { spotify = nil }
    }

    // MARK: Channels

    func channels() async throws -> [YouTubeChannel] {
        guard let youTube else { throw Self.signedOut(.youTube) }
        return try await noticingExpiry(.youTube) { try await youTube.channels() }
    }

    func select(_ channel: YouTubeChannel) {
        guard var session = saved.youTube, session.pageID != channel.pageID || session.userIndex != channel.userIndex else { return }
        session.pageID = channel.pageID
        session.userIndex = channel.userIndex
        let account = MusicAccount(service: .youTube, name: channel.name, artworkURL: channel.artworkURL)
        guard (try? save({
            $0.youTube = session
            $0.set(account)
        })) != nil else { return }
        youTubeChanged?()
    }

    // MARK: Library

    func playlists(of service: MusicService) async throws -> [PlaylistSummary] {
        switch service {
        case .youTube:
            guard let youTube else { throw Self.signedOut(service) }
            return try await noticingExpiry(service) { try await youTube.catalog.savedPlaylists() }
        case .spotify:
            let client = try spotifyClient()
            return try await noticingExpiry(service) { try await client.playlists() }
        }
    }

    func songs(of service: MusicService, playlist: String?) async throws -> ImportedList {
        switch service {
        case .youTube:
            guard let youTube else { throw Self.signedOut(service) }
            let list = try await noticingExpiry(service) { try await youTube.catalog.editablePlaylist(id: playlist ?? YouTubeLibrary.likedID) }
            return ImportedList(title: list.title, rows: [], tracks: list.entries.map(\.track))
        case .spotify:
            let client = try spotifyClient()
            return try await noticingExpiry(service) {
                if let playlist { try await client.playlist(id: playlist) } else { try await client.likedSongs() }
            }
        }
    }

    func spotifyRecommendations() async throws -> [RecommendedSong] {
        let client = try spotifyClient()
        return try await noticingExpiry(.spotify) { try await client.recommendations() }
    }

    /// Nil without a working login.
    var connectedSpotify: SpotifyClient? {
        account(for: .spotify)?.isExpired == false ? try? spotifyClient() : nil
    }

    private func spotifyClient() throws -> SpotifyClient {
        load()
        if let spotify { return spotify }
        guard let cookie = saved.spotify else { throw Self.signedOut(.spotify) }
        let client = makeSpotify(cookie)
        spotify = client
        return client
    }

    private static func signedOut(_ service: MusicService) -> LastWaveError { .invalidInput("Sign in to \(service.title) first.") }

    /// Remembers when a service turns the login away, so that the user is asked to sign in again.
    func noticingExpiry<Value: Sendable>(_ service: MusicService, _ work: @Sendable () async throws -> Value) async throws -> Value {
        do {
            let value = try await work()
            if account(for: service)?.isExpired == true { mark(service, isExpired: false) }
            return value
        } catch LastWaveError.http(status: 401) {
            mark(service, isExpired: true)
            throw LastWaveError.badResponse("Your \(service.title) login has expired. Sign in again under Settings, Accounts.")
        }
    }

    private func mark(_ service: MusicService, isExpired: Bool) {
        guard var account = account(for: service) else { return }
        account.isExpired = isExpired
        try? save { $0.set(account) }
    }

    // MARK: Keychain

    @discardableResult
    private func load() -> Bool {
        if isLoaded { return true }
        do {
            if let data = try storage.load() { saved = (try? JSONDecoder().decode(Saved.self, from: data)) ?? Saved() }
        } catch {
            // Before the first unlock the Keychain can't be read; a later call tries again.
            return false
        }
        session.current = saved.youTube
        isLoaded = true
        return true
    }

    private func save(_ change: (inout Saved) -> Void) throws {
        guard load() else { throw LastWaveError.badResponse("The login can't be saved until this device has been unlocked.") }
        var new = saved
        change(&new)
        do {
            try storage.save(JSONEncoder().encode(new))
        } catch {
            throw LastWaveError.badResponse("The login works, but it couldn't be saved on this device.")
        }
        saved = new
        session.current = new.youTube
    }
}
