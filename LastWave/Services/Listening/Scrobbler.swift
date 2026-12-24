import Foundation
import Network
import Observation

/// Sends plays to Last.fm and ListenBrainz. Each account has its own queue on disk, so a play leaves it only
/// when its service has answered.
@MainActor
@Observable
final class Scrobbler: Scrobbling {
    private var logins: [ScrobbleLogin] = []
    private var queues: [ScrobbleService: [Listen]] = [:]

    /// Where the services' own histories are kept; disconnecting forgets them.
    @ObservationIgnored let serviceListens: ServiceListens
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isOnline = true
    /// Keys and token of the Last.fm sign-in that waits for the user's permission.
    @ObservationIgnored private var pending: (apiKey: String, secret: String, token: String)?
    @ObservationIgnored private var sending: [ScrobbleService: Task<Void, Never>] = [:]
    @ObservationIgnored private var retries: [ScrobbleService: Task<Void, Never>] = [:]
    @ObservationIgnored private var failuresInARow: [ScrobbleService: Int] = [:]
    /// The service asked for silence until then.
    @ObservationIgnored private var pausedUntil: [ScrobbleService: Date] = [:]
    @ObservationIgnored private var announcing: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?

    @ObservationIgnored private let storage: SecretStorage
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let fetch: ServiceFetch
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void

    init(
        storage: SecretStorage = .keychain(service: "in.clashprojects.lastwave.scrobbling"),
        folder: URL = .applicationSupportDirectory.appending(path: "Scrobbles"),
        historyFolder: URL = .cachesDirectory.appending(path: "ServiceListens"),
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 20, totalTimeout: 60),
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        watchesNetwork: Bool = true
    ) {
        self.storage = storage
        self.folder = folder
        self.fetch = fetch
        self.sleep = sleep
        serviceListens = ServiceListens(folder: historyFolder, fetch: fetch, sleep: sleep)
        for service in ScrobbleService.allCases { queues[service] = readQueue(of: service) }
        load()
        if watchesNetwork {
            Task { [weak self] in
                for await path in NWPathMonitor() {
                    guard let self else { return }
                    self.connectionChanged(isOnline: path.status == .satisfied)
                }
            }
        }
        sendAll()
    }

    var accounts: [ScrobbleAccount] { logins.map(\.account) }

    /// A play that waits for two services is one play.
    var waitingCount: Int { Set(queues.values.joined().map(\.id)).count }

    func login(for service: ScrobbleService) -> ScrobbleLogin? {
        load()
        return logins.first { $0.account.service == service }
    }

    // MARK: Accounts

    func connectListenBrainz(token: String) async throws {
        let token = token.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        guard !token.isEmpty else { throw LastWaveError.invalidInput("Paste your ListenBrainz token first.") }
        try connect(try await ListenBrainz.login(token: token, fetch: fetch))
    }

    func startLastFM(apiKey: String, secret: String) async throws -> URL {
        // Both are 32 hex digits; anything else came along with the paste.
        let (apiKey, secret) = (apiKey.lowercased().filter(\.isHexDigit), secret.lowercased().filter(\.isHexDigit))
        guard apiKey.count == 32 else { throw LastWaveError.invalidInput("That doesn't look like a Last.fm API key.") }
        guard secret.count == 32 else { throw LastWaveError.invalidInput("That doesn't look like a Last.fm shared secret.") }
        let token = try await LastFM.requestToken(apiKey: apiKey, secret: secret, fetch: fetch)
        guard let page = LastFM.approvalPage(apiKey: apiKey, token: token) else {
            throw LastWaveError.badResponse("Last.fm sent an unreadable answer.")
        }
        pending = (apiKey, secret, token)
        return page
    }

    func finishLastFM() async throws {
        guard let pending else { throw LastWaveError.invalidInput("Please start the Last.fm sign-in again.") }
        let login = try await LastFM.session(apiKey: pending.apiKey, secret: pending.secret, token: pending.token, fetch: fetch)
        try connect(login)
        self.pending = nil
    }

    private func connect(_ login: ScrobbleLogin) throws {
        guard load() else { throw LastWaveError.badResponse("The login can't be saved until this device has been unlocked.") }
        let service = login.account.service
        let old = logins.firstIndex { $0.account.service == service }
        let isSameUser = old.map { logins[$0].account.username.lowercased() == login.account.username.lowercased() } ?? false
        var list = logins
        if let old { list[old] = login } else { list.append(login) }
        do {
            try storage.save(JSONEncoder().encode(list))
        } catch {
            throw LastWaveError.badResponse("The login works, but it couldn't be saved on this device.")
        }
        // Plays that waited belong to the user who heard them.
        if !isSameUser { forget(service) }
        logins = list
        pausedUntil[service] = nil
        send(to: service)
    }

    func setEnabled(_ service: ScrobbleService, _ enabled: Bool) {
        change(service) { $0.isEnabled = enabled }
        send(to: service)
    }

    func disconnect(_ service: ScrobbleService) {
        guard load() else { return }
        logins.removeAll { $0.account.service == service }
        try? storage.save(JSONEncoder().encode(logins))
        forget(service)
    }

    private func forget(_ service: ScrobbleService) {
        sending.removeValue(forKey: service)?.cancel()
        retries.removeValue(forKey: service)?.cancel()
        failuresInARow[service] = nil
        pausedUntil[service] = nil
        queues[service] = []
        saveQueue(of: service)
        Task { [serviceListens] in await serviceListens.forget(service) }
    }

    private func change(_ service: ScrobbleService, _ edit: (inout ScrobbleAccount) -> Void) {
        guard load(), let index = logins.firstIndex(where: { $0.account.service == service }) else { return }
        edit(&logins[index].account)
        try? storage.save(JSONEncoder().encode(logins))
    }

    /// The Keychain is locked after a restart until the first unlock. Until it has been read nothing is written to it.
    @discardableResult
    private func load() -> Bool {
        if isLoaded { return true }
        do {
            logins = try storage.load().flatMap { try? JSONDecoder().decode([ScrobbleLogin].self, from: $0) } ?? []
            isLoaded = true
        } catch {
            isLoaded = false
        }
        return isLoaded
    }

    // MARK: Plays

    func nowPlaying(_ track: Track) {
        load()
        let listen = Listen(track, startedAt: .now, duration: track.duration ?? 0).cleaned
        announcing?.cancel()
        let ready = logins.filter { isReady($0.account.service) }
        announcing = Task { [fetch] in
            // Only for show, so a failure is not repeated.
            await withTaskGroup(of: Void.self) { group in
                for login in ready {
                    group.addTask {
                        switch login.account.service {
                        case .lastFM: _ = try? await LastFM.nowPlaying(listen, login: login, fetch: fetch)
                        case .listenBrainz: _ = try? await ListenBrainz.nowPlaying(listen, login: login, fetch: fetch)
                        }
                    }
                }
            }
        }
    }

    func scrobble(_ listen: Listen) {
        load()
        let listen = listen.cleaned
        guard !listen.title.isEmpty, !listen.artist.isEmpty else { return }
        for account in accounts where account.isEnabled {
            queues[account.service, default: []].append(listen)
            saveQueue(of: account.service)
            send(to: account.service)
        }
    }

    func connectionChanged(isOnline: Bool) {
        self.isOnline = isOnline
        sendAll()
    }

    private func sendAll() {
        for service in ScrobbleService.allCases { send(to: service) }
    }

    private func isReady(_ service: ScrobbleService) -> Bool {
        guard isOnline, pausedUntil[service].map({ $0 <= .now }) ?? true,
              let account = accounts.first(where: { $0.service == service }) else { return false }
        return account.isEnabled && account.problem == nil
    }

    private func send(to service: ScrobbleService) {
        guard sending[service] == nil, isReady(service), queues[service]?.isEmpty == false else { return }
        retries.removeValue(forKey: service)?.cancel()
        sending[service] = Task {
            await empty(service)
            if !Task.isCancelled { sending[service] = nil }
        }
    }

    /// Oldest first, until the queue is empty or the service has to be left alone.
    private func empty(_ service: ScrobbleService) async {
        /// Plays to send one by one, because one of them spoiled their batch.
        var singles = 0
        while isReady(service), let login = login(for: service), let queue = queues[service], !queue.isEmpty {
            let batch = Array(queue.prefix(singles > 0 ? 1 : LastFM.batchSize))
            do {
                let done: [Listen]
                switch service {
                case .lastFM: done = try await LastFM.scrobble(batch, login: login, fetch: fetch)
                case .listenBrainz:
                    try await ListenBrainz.scrobble(batch, login: login, fetch: fetch)
                    done = batch
                }
                if Task.isCancelled { return }
                failuresInARow[service] = nil
                singles = max(0, singles - 1)
                take(done, from: service)
                if done.count < batch.count { return retry(service, after: 3_600) }
            } catch {
                if Task.isCancelled { return }
                switch (error as? ScrobbleFailure)?.kind {
                case .refused:
                    if batch.count > 1 {
                        singles = batch.count
                    } else {
                        take(batch, from: service)
                        singles = max(0, singles - 1)
                    }
                case .login: return change(service) { $0.problem = error.localizedDescription }
                case .later(let wait): return retry(service, after: wait)
                case nil: return retry(service, after: 0)
                }
            }
        }
    }

    private func retry(_ service: ScrobbleService, after wait: TimeInterval) {
        let failures = failuresInARow[service, default: 0]
        failuresInARow[service] = failures + 1
        if wait > 0 { pausedUntil[service] = Date(timeIntervalSinceNow: wait) }
        let delay = max(wait, min(10 * pow(2, Double(failures)), 1_800))
        retries[service] = Task { [sleep] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            pausedUntil[service] = nil
            retries[service] = nil
            send(to: service)
        }
    }

    private func take(_ done: [Listen], from service: ScrobbleService) {
        let ids = Set(done.map(\.id))
        queues[service]?.removeAll { ids.contains($0.id) }
        saveQueue(of: service)
    }

    // MARK: Disk

    /// Returns once the queues on disk are up to date.
    func finishSaving() async { await saving?.value }

    private func queueURL(of service: ScrobbleService) -> URL { folder.appending(path: "\(service.rawValue).json") }

    private func readQueue(of service: ScrobbleService) -> [Listen] {
        let file = queueURL(of: service)
        guard let data = try? Data(contentsOf: file) else { return [] }
        do {
            return try JSONDecoder().decode([Listen].self, from: data)
        } catch {
            // Kept, or the next save would destroy the plays in it.
            try? FileManager.default.moveItem(at: file, to: folder.appending(path: "\(service.rawValue)-damaged-\(UUID().uuidString).json"))
            return []
        }
    }

    private func saveQueue(of service: ScrobbleService) {
        saving = Task.detached(priority: .utility) { [saving, folder, file = queueURL(of: service), queue = queues[service] ?? []] in
            await saving?.value
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(queue).write(to: file, options: .atomic)
        }
    }
}
