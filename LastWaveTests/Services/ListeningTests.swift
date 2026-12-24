import Foundation
import Synchronization
import Testing
@testable import LastWave

private let hour: TimeInterval = 3_600

private func play(_ title: String, ago: TimeInterval = hour) -> Listen {
    Listen(title: title, artist: "Artist", startedAt: Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - ago).rounded()), duration: 200)
}

/// The fields of a Last.fm request.
private func form(_ request: URLRequest) -> [String: String] {
    var parts = URLComponents()
    parts.percentEncodedQuery = request.httpBody.map { String(decoding: $0, as: UTF8.self) }
    return Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
}

private func isListenBrainz(_ request: URLRequest) -> Bool { request.url?.host() == "api.listenbrainz.org" }

/// Both services, working; `scrobbles` decides about the plays.
private func services(
    scrobbles: @escaping @Sendable (URLRequest) throws -> ServiceStub.Answer = { isListenBrainz($0) ? accepted : lastFMAnswer($0) }
) -> ServiceStub {
    ServiceStub { request in
        if request.url?.path.hasSuffix("validate-token") == true { return .init(body: #"{"valid":true,"user_name":"listener"}"#) }
        if isListenBrainz(request) { return try scrobbles(request) }
        return switch form(request)["method"] {
        case "auth.getToken": .init(body: #"{"token":"request-token"}"#)
        case "auth.getSession": .init(body: #"{"session":{"name":"listener","key":"session-key"}}"#)
        default: try scrobbles(request)
        }
    }
}

private let accepted = ServiceStub.Answer(body: #"{"status":"ok"}"#)

/// Accepts every play, apart from those whose title has a code.
private func lastFMAnswer(_ request: URLRequest, codes: [String: String] = [:]) -> ServiceStub.Answer {
    let fields = form(request)
    let results = (0..<50).compactMap { fields["track[\($0)]"] }.map { #"{"ignoredMessage":{"code":"\#(codes[$0] ?? "0")"}}"# }
    let list = results.count == 1 ? results[0] : "[\(results.joined(separator: ","))]"
    return .init(body: #"{"scrobbles":{"scrobble":\#(list)}}"#)
}

private extension ServiceStub {
    /// What Last.fm was asked to scrobble, request by request.
    var lastFMBatches: [[String]] {
        requests(to: "/2.0/").map(form).filter { $0["method"] == "track.scrobble" }.map { fields in
            (0..<50).compactMap { fields["track[\($0)]"] }
        }
    }

    var listenBrainzBatches: [[String]] {
        requests(to: "submit-listens").compactMap(\.httpBody).map { body in
            JSONNode(body)["payload"].array.compactMap { $0["track_metadata", "track_name"].string }
        }
    }
}

@MainActor
struct ScrobblerTests {
    private let folder = temporaryFolder()
    private let key = String(repeating: "a", count: 32)

    private final class Box: Sendable { let data = Mutex<Data?>(nil) }
    private let box = Box()

    private func makeScrobbler(
        _ server: ServiceStub, sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in }
    ) -> Scrobbler {
        let box = box
        return Scrobbler(
            storage: SecretStorage(load: { box.data.withLock { $0 } }, save: { new in box.data.withLock { $0 = new } }),
            folder: folder.appending(path: "queue"), historyFolder: folder.appending(path: "history"),
            fetch: server.fetch, sleep: sleep, watchesNetwork: false
        )
    }

    private func connectLastFM(_ scrobbler: Scrobbler) async throws {
        _ = try await scrobbler.startLastFM(apiKey: key, secret: key)
        try await scrobbler.finishLastFM()
    }

    @Test func signatureMatchesAFixedVector() {
        // Computed with Python's hashlib. "[1]" sorts after "[10]".
        let fields = [
            "method": "track.scrobble", "api_key": key, "sk": "session-key", "artist[0]": "Beyonc\u{E9}", "track[0]": "Halo",
            "timestamp[0]": "1700000000", "artist[1]": "B", "artist[10]": "C", "format": "json", "callback": "x",
        ]
        #expect(LastFM.signature(of: fields, secret: "test-secret") == "c54e84a9797cb4f78b56c222b800e57a")
    }

    @Test func lastFMSignIn() async throws {
        let server = services()
        let scrobbler = makeScrobbler(server)
        await #expect(throws: LastWaveError.self) { try await scrobbler.startLastFM(apiKey: "short", secret: key) }
        let page = try await scrobbler.startLastFM(apiKey: " \(key.uppercased())\n", secret: key)
        #expect(page.absoluteString == "https://www.last.fm/api/auth/?api_key=\(key)&token=request-token")
        #expect(scrobbler.accounts.isEmpty)
        try await scrobbler.finishLastFM()
        #expect(scrobbler.accounts == [ScrobbleAccount(service: .lastFM, username: "listener")])
        for request in server.requests(to: "/2.0/") {
            #expect(request.url?.query() == nil)
            let fields = form(request)
            #expect(fields["api_sig"] == LastFM.signature(of: fields, secret: key))
        }
        #expect(makeScrobbler(server).accounts == scrobbler.accounts)
    }

    @Test func twoAccountsEachGetAPlayOnce() async throws {
        let server = services()
        let scrobbler = makeScrobbler(server)
        try await connectLastFM(scrobbler)
        try await scrobbler.connectListenBrainz(token: " token-1\n")
        scrobbler.scrobble(play("Song (Official Video)"))
        #expect(scrobbler.waitingCount == 1)
        #expect(await becomesTrue { scrobbler.waitingCount == 0 })
        #expect(server.lastFMBatches == [["Song"]])
        #expect(server.listenBrainzBatches == [["Song"]])
        #expect(server.requests(to: "submit-listens").first?.value(forHTTPHeaderField: "Authorization") == "Token token-1")
    }

    @Test func offlinePlaysSurviveARestartAndKeepTheirTime() async throws {
        let isDown = Mutex(true)
        let server = services { request in
            if isDown.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return lastFMAnswer(request)
        }
        let first = makeScrobbler(server) { _ in try await Task.sleep(for: .seconds(600)) }
        try await connectLastFM(first)
        let (older, newer) = (play("Older", ago: 5 * hour), play("Newer"))
        first.scrobble(older)
        first.scrobble(newer)
        #expect(await becomesTrue { !server.lastFMBatches.isEmpty })
        await first.finishSaving()
        #expect(first.waitingCount == 2)

        isDown.withLock { $0 = false }
        let sent = server.lastFMBatches.count
        let second = makeScrobbler(server)
        #expect(second.waitingCount == 2)
        #expect(await becomesTrue { second.waitingCount == 0 })
        #expect(Array(server.lastFMBatches.dropFirst(sent)) == [["Older", "Newer"]])
        let fields = try #require(server.requests(to: "/2.0/").last.map(form))
        #expect(fields["timestamp[0]"] == String(Int(older.startedAt.timeIntervalSince1970)))
        #expect(fields["timestamp[1]"] == String(Int(newer.startedAt.timeIntervalSince1970)))
    }

    @Test func thePhoneComingOnlineSendsAtOnce() async throws {
        let scrobbler = makeScrobbler(services())
        try await connectLastFM(scrobbler)
        scrobbler.connectionChanged(isOnline: false)
        scrobbler.scrobble(play("Song"))
        #expect(scrobbler.waitingCount == 1)
        scrobbler.connectionChanged(isOnline: true)
        #expect(await becomesTrue { scrobbler.waitingCount == 0 })
    }

    @Test func aBusyServiceIsLeftAloneForAsLongAsItAsks() async throws {
        let isBusy = Mutex(true)
        let waits = Mutex<[TimeInterval]>([])
        let server = services { request in
            isBusy.withLock { let was = $0; $0 = false; return was }
                ? .init(status: 429, body: #"{"error":29,"message":"Rate limit"}"#, headers: ["Retry-After": "77"])
                : lastFMAnswer(request)
        }
        let scrobbler = makeScrobbler(server) { wait in waits.withLock { $0.append(wait) } }
        try await connectLastFM(scrobbler)
        scrobbler.scrobble(play("Song"))
        #expect(await becomesTrue { scrobbler.waitingCount == 0 })
        #expect(waits.withLock { $0 } == [77])
        #expect(server.lastFMBatches.count == 2)
    }

    @Test func aRefusedPlayDoesNotHoldUpTheOthers() async throws {
        let server = services { request in
            guard isListenBrainz(request) else { return lastFMAnswer(request, codes: ["Bad": "3"]) }
            let isBad = request.httpBody.map { String(decoding: $0, as: UTF8.self).contains("Bad") } ?? false
            return isBad ? .init(status: 400, body: #"{"code":400,"error":"Invalid"}"#) : accepted
        }
        let scrobbler = makeScrobbler(server)
        try await connectLastFM(scrobbler)
        try await scrobbler.connectListenBrainz(token: "token-1")
        scrobbler.connectionChanged(isOnline: false)
        for title in ["One", "Bad", "Two"] { scrobbler.scrobble(play(title)) }
        scrobbler.connectionChanged(isOnline: true)
        #expect(await becomesTrue { scrobbler.waitingCount == 0 })
        #expect(server.lastFMBatches == [["One", "Bad", "Two"]])
        #expect(server.listenBrainzBatches == [["One", "Bad", "Two"], ["One"], ["Bad"], ["Two"]])
        #expect(scrobbler.accounts.allSatisfy { $0.problem == nil })
    }

    @Test(arguments: [4, 9, 10, 26])
    func anInvalidLoginKeepsTheQueue(code: Int) async throws {
        let isValid = Mutex(false)
        let server = services { request in
            isValid.withLock { $0 } ? lastFMAnswer(request) : .init(status: 403, body: #"{"error":\#(code),"message":"No"}"#)
        }
        let scrobbler = makeScrobbler(server)
        try await connectLastFM(scrobbler)
        scrobbler.scrobble(play("Song"))
        #expect(await becomesTrue { scrobbler.accounts.first?.problem != nil })
        scrobbler.scrobble(play("Another"))
        #expect(scrobbler.waitingCount == 2)
        #expect(server.lastFMBatches.count == 1)

        isValid.withLock { $0 = true }
        try await connectLastFM(scrobbler)
        #expect(await becomesTrue { scrobbler.waitingCount == 0 })
        #expect(scrobbler.accounts.first?.problem == nil)
        #expect(server.lastFMBatches.last == ["Song", "Another"])
    }

    @Test func listenBrainzTokensCanStopWorking() async throws {
        let scrobbler = makeScrobbler(services { _ in .init(status: 401) })
        try await scrobbler.connectListenBrainz(token: "token-1")
        scrobbler.scrobble(play("Song"))
        #expect(await becomesTrue { scrobbler.accounts.first?.problem != nil })
        #expect(scrobbler.waitingCount == 1)
    }

    @Test func offSendsNothingAndDisconnectForgets() async throws {
        let server = services { _ in throw URLError(.timedOut) }
        let scrobbler = makeScrobbler(server) { _ in try await Task.sleep(for: .seconds(600)) }
        try await scrobbler.connectListenBrainz(token: "token-1")
        scrobbler.setEnabled(.listenBrainz, false)
        scrobbler.scrobble(play("Ignored"))
        #expect(scrobbler.waitingCount == 0)
        scrobbler.setEnabled(.listenBrainz, true)
        scrobbler.scrobble(play("Song"))
        #expect(scrobbler.waitingCount == 1)
        scrobbler.disconnect(.listenBrainz)
        #expect(scrobbler.waitingCount == 0)
        await scrobbler.finishSaving()
        let again = makeScrobbler(server)
        #expect(again.accounts.isEmpty && again.waitingCount == 0)
        #expect(box.data.withLock { $0.map { !String(decoding: $0, as: UTF8.self).contains("token-1") } } == true)
    }
}

@MainActor
struct ListenStoreTests {
    private let folder = temporaryFolder()

    private func makeStore(_ server: ServiceStub = services(), login: ScrobbleLogin? = nil) throws -> ListenStore {
        let data = try login.map { try JSONEncoder().encode([$0]) }
        let scrobbler = Scrobbler(
            storage: SecretStorage(load: { data }, save: { _ in }), folder: folder.appending(path: "queue"),
            historyFolder: folder.appending(path: "history"), fetch: server.fetch, sleep: { _ in }, watchesNetwork: false
        )
        return ListenStore(scrobbler: scrobbler, folder: folder.appending(path: "listens"))
    }

    private func titles(_ store: ListenStore, _ source: StatsSource = .local, days: Double = 400, refresh: Bool = false) async throws -> [String] {
        try await store.history(from: source, since: Date(timeIntervalSinceNow: -days * 24 * hour), refresh: refresh).listens.map(\.title)
    }

    @Test func playsAreKeptPastAThousandAndAcrossMonths() async throws {
        let store = try makeStore()
        for index in 0..<1_200 { store.add(play("\(index)", ago: Double(1_200 - index) * 6 * hour)) }
        #expect(store.localRevision == 1_200)
        let all = try await titles(try makeStoreAfterWriting(store))
        #expect(all.count == 1_200)
        #expect(all.first == "1199" && all.last == "0")
        #expect(try await titles(store, days: 1.1) == ["1199", "1198", "1197", "1196"])
        store.clearLocal()
        #expect(try await titles(store).isEmpty)
    }

    private func makeStoreAfterWriting(_ store: ListenStore) async throws -> ListenStore {
        _ = try await titles(store)
        return try makeStore()
    }

    @Test func aDamagedMonthKeepsWhatCanBeRead() async throws {
        let store = try makeStore()
        let listens = [play("One", ago: 2), play("Two", ago: 1)]
        for listen in listens { store.add(listen) }
        _ = try await titles(store)
        let listensFolder = folder.appending(path: "listens")
        let file = try #require(try FileManager.default.contentsOfDirectory(at: listensFolder, includingPropertiesForKeys: nil).last)
        try (try Data(contentsOf: file) + Data(#"{"title":"Cut o"#.utf8)).write(to: file)

        let again = try makeStore()
        again.add(play("Three", ago: 0))
        #expect(try await titles(again).first == "Three")
        #expect(try await Set(titles(try makeStore())) == ["One", "Two", "Three"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: listensFolder.path).contains { $0.contains("damaged") })
    }

    private let lastFM = ScrobbleLogin(
        account: ScrobbleAccount(service: .lastFM, username: "listener"), token: "session-key", apiKey: "key", secret: "secret"
    )

    @Test func lastFMPagesThenOnlyWhatIsNew() async throws {
        let isDown = Mutex(false)
        let now = Int(Date.now.timeIntervalSince1970)
        let server = services { request in
            if isDown.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            let fields = form(request)
            let page = Int(fields["page"] ?? "") ?? 0
            let from = Int(fields["from"] ?? "") ?? 0
            let plays = [(now - 100, "New"), (now - 20 * 86_400, "Old"), (now - 40 * 86_400, "Older")].filter { $0.0 >= from }
            let playing = ##"{"name":"Now","artist":{"#text":"A"},"@attr":{"nowplaying":"true"}}"##
            let track = plays.indices.contains(page - 1) ? [
                ##"{"name":"\##(plays[page - 1].1)","artist":{"#text":"A"},"album":{"#text":""},"date":{"uts":"\##(plays[page - 1].0)"}}"##,
            ] : []
            let list = ([playing] + track).joined(separator: ",")
            return .init(body: #"{"recenttracks":{"track":[\#(list)],"@attr":{"totalPages":"\#(plays.count)"}}}"#)
        }
        let store = try makeStore(server, login: lastFM)
        #expect(try await titles(store, .service(.lastFM), days: 30) == ["New", "Old"])
        let first = server.requests(to: "/2.0/").count
        #expect(first == 2)
        // A recent answer is used again, a longer period fetches only the missing part.
        #expect(try await titles(store, .service(.lastFM), days: 10) == ["New"])
        #expect(server.requests(to: "/2.0/").count == first)
        #expect(try await titles(store, .service(.lastFM), days: 365) == ["New", "Old", "Older"])

        // After a restart without a connection the saved copy says how old it is.
        isDown.withLock { $0 = true }
        let offline = try await makeStore(server, login: lastFM)
            .history(from: .service(.lastFM), since: Date(timeIntervalSinceNow: -365 * 86_400), refresh: true)
        #expect(offline.listens.map(\.title) == ["New", "Old", "Older"])
        #expect(offline.savedAt != nil && offline.listens.allSatisfy { $0.duration == 0 })
    }

    @Test func aServiceThatNeverAnsweredIsAnError() async throws {
        let store = try makeStore(services { _ in throw URLError(.notConnectedToInternet) }, login: lastFM)
        await #expect(throws: URLError.self) { try await titles(store, .service(.lastFM)) }
        await #expect(throws: LastWaveError.self) { try await titles(store, .service(.listenBrainz)) }
    }

    @Test func listenBrainzPagesByTime() async throws {
        let now = Int(Date.now.timeIntervalSince1970)
        // Three plays per page; two share a second at a page's end.
        let plays = [(now - 10, "A"), (now - 20, "B"), (now - 30, "C"), (now - 30, "D"), (now - 40, "E"), (now - 9 * 86_400, "Past")]
        let server = services { request in
            let items = URLComponents(string: request.url?.absoluteString ?? "")?.queryItems ?? []
            let before = items.first { $0.name == "max_ts" }?.value.flatMap { Int($0) } ?? .max
            let page = plays.filter { $0.0 < before }.prefix(3).map {
                #"{"listened_at":\#($0.0),"track_metadata":{"track_name":"\#($0.1)","artist_name":"X","additional_info":{"duration_ms":180500}}}"#
            }
            return .init(body: #"{"payload":{"listens":[\#(page.joined(separator: ","))]}}"#)
        }
        let login = ScrobbleLogin(account: ScrobbleAccount(service: .listenBrainz, username: "a b"), token: "token-1")
        let history = try await makeStore(server, login: login)
            .history(from: .service(.listenBrainz), since: Date(timeIntervalSinceNow: -86_400), refresh: false)
        #expect(history.listens.map(\.title) == ["A", "B", "C", "D", "E"])
        #expect(history.isComplete && history.savedAt == nil)
        #expect(history.listens.first?.duration == 180.5)
        #expect(server.requests(to: "/1/user/").first?.url?.path(percentEncoded: true) == "/1/user/a%20b/listens")
    }
}
