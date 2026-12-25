import Foundation
import Observation

/// One line to the Jam server; tests pass a fake.
struct JamSocket: Sendable {
    var send: @Sendable (String) -> Void
    var receive: @Sendable () async throws -> String
    var close: @Sendable () -> Void

    static let live: @Sendable () -> JamSocket = {
        let task = URLSession.shared.webSocketTask(with: URL(string: "wss://jam.clashgram.org/ws")!)
        task.resume()
        return JamSocket(
            send: { task.send(.string($0)) { _ in } },
            receive: {
                switch try await task.receive() {
                case .string(let text): text
                case .data(let data): String(decoding: data, as: UTF8.self)
                @unknown default: ""
                }
            },
            close: { task.cancel(with: .normalClosure, reason: nil) }
        )
    }
}

/// A room on the Jam server, shared with LastWave on Android.
@MainActor
@Observable
final class JamSession: JamProviding {
    private(set) var state = JamState.idle
    private(set) var messages: [JamMessage] = []
    private(set) var notice: String?

    @ObservationIgnored private let player: any PlayerControlling
    @ObservationIgnored private let follower: JamFollower
    @ObservationIgnored private let connect: @Sendable () -> JamSocket
    @ObservationIgnored private let fetch: ServiceFetch
    @ObservationIgnored private var socket: JamSocket?
    @ObservationIgnored private var line: Task<Void, Never>?
    @ObservationIgnored private var pulse: Task<Void, Never>?
    /// Who to come back as when the connection breaks.
    @ObservationIgnored private var seat: (code: String, name: String, isTaken: Bool)?
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var sentQueue: [JamSong] = []

    @ObservationIgnored private let now: @MainActor () -> Date

    /// The server keeps a room for a while after everybody has gone, so a room is worth about five minutes of trying.
    private static let mostRetries = 12
    private static let mostFirstRetries = 4
    private static let mostMessages = 100
    private static let noNames: Set<String> = ["", "listener", "host", "guest", "user", "anonymous"]

    init(
        player: any PlayerControlling, catalog: any MusicCatalog, connect: @escaping @Sendable () -> JamSocket = JamSocket.live,
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 8, totalTimeout: 10), now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.player = player
        self.connect = connect
        self.fetch = fetch
        self.now = now
        follower = JamFollower(player: player, catalog: catalog)
    }

    // MARK: Rooms

    func start(as name: String, isOpen: Bool) {
        let name = Self.clean(name, or: "Host")
        hangUp()
        seat = ("", name, false)
        open("create_room", ["name": name, "room_mode": Self.mode(isOpen)])
    }

    func join(_ code: String, as name: String) {
        let code = JamLink.code(in: code)
        hangUp()
        guard !code.isEmpty else { return state = .failed("Enter the code of a room.") }
        // Everybody in a station would otherwise be called the same.
        if JamStation.all.contains(where: { $0.id == code }), Self.noNames.contains(Self.clean(name, or: "").lowercased()) {
            return state = .failed("Choose your own name to join this public room.")
        }
        seat = (code, Self.clean(name, or: "Listener"), false)
        join()
    }

    private func join() {
        guard let seat else { return }
        open("join_room", ["room_code": seat.code, "name": seat.name])
    }

    func leave() {
        send("leave_room")
        hangUp()
    }

    func setOpen(_ isOpen: Bool) {
        guard let room, room.isHost else { return }
        send("change_room_mode", ["room_mode": Self.mode(isOpen)])
    }

    func setCohost(_ member: JamMember.ID, _ isCohost: Bool) { send(isCohost ? "grant_host" : "revoke_host", ["user_id": member]) }

    func send(_ text: String, replyingTo message: JamMessage.ID?) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var fields: [String: Any] = ["text": text]
        fields["reply_to_id"] = message
        send("send_chat", fields)
    }

    func listeners() async -> [String: Int] {
        guard let url = URL(string: "https://jam.clashgram.org/rooms"), let (data, response) = try? await fetch(URLRequest(url: url)),
              response.statusCode == 200 else { return [:] }
        return JSONNode(data)["rooms"].array.reduce(into: [:]) { counts, room in
            if let code = room["code"].string { counts[code] = room["participants"].int }
        }
    }

    private static func clean(_ name: String, or fallback: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? fallback : String(name.prefix(30))
    }

    private static func mode(_ isOpen: Bool) -> String { isOpen ? "collaborative" : "host_only" }

    // MARK: Connection

    private func open(_ type: String, _ fields: [String: Any]) {
        disconnect()
        player.staysAwake = true
        state = .joining
        let socket = connect()
        self.socket = socket
        send(type, fields)
        line = Task {
            do {
                while !Task.isCancelled {
                    let text = try await socket.receive()
                    guard !Task.isCancelled else { return }
                    handle(JSONNode(Data(text.utf8)))
                }
            } catch {
                guard !Task.isCancelled else { return }
                lost()
            }
        }
        pulse = Task {
            var beats = 0
            var last = now()
            while (try? await Task.sleep(for: .milliseconds(500))) != nil {
                // The phone was asleep, and the server has long given this seat away.
                if now().timeIntervalSince(last) > 20, seat?.isTaken == true { return join() }
                last = now()
                beats += 1
                if beats % 50 == 0 { send("ping") }
                report()
            }
        }
    }

    /// Phones change networks all the time, so a few new attempts come before giving up.
    private func lost() {
        disconnect()
        guard let seat, !seat.code.isEmpty, retries < (seat.isTaken ? Self.mostRetries : Self.mostFirstRetries) else {
            hangUp()
            state = .failed("The connection to the room was lost.")
            return
        }
        retries += 1
        state = .joining
        line = Task {
            try? await Task.sleep(for: .seconds(min(30, 1 << retries)))
            guard !Task.isCancelled else { return }
            join()
        }
    }

    private func disconnect() {
        line?.cancel()
        pulse?.cancel()
        socket?.close()
        socket = nil
        follower.reset()
        sentQueue = []
        player.allowsAutoplay = true
    }

    private func hangUp() {
        disconnect()
        player.staysAwake = false
        seat = nil
        retries = 0
        state = .idle
        messages = []
        notice = nil
    }

    private func send(_ type: String, _ payload: [String: Any]? = nil) {
        var message: [String: Any] = ["type": type]
        message["payload"] = payload
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        socket?.send(String(decoding: data, as: UTF8.self))
    }

    // MARK: To the room

    private func report() {
        guard let room else { return }
        // The server would add the error of this phone's clock to the position if it were told the time.
        for change in follower.changes(in: room) {
            switch change {
            case .play(let position): act("play", at: position, isPlaying: true)
            case .pause(let position): act("pause", at: position, isPlaying: false)
            case .seek(let position): act("seek", at: position, isPlaying: player.looksPlaying)
            case .song(let song, let position, let isPlaying): act("change_track", at: position, isPlaying: isPlaying, song: song)
            }
        }
        guard room.isMainHost, let index = player.currentIndex else { return }
        let queue = player.queue.dropFirst(index + 1).prefix(5).map { JamFollower.song($0.track) }
        if queue != sentQueue {
            sentQueue = queue
            send("queue_update", ["queue": queue.map(Self.fields)])
        }
    }

    private func act(_ action: String, at position: TimeInterval, isPlaying: Bool, song: JamSong? = nil) {
        var fields: [String: Any] = ["action": action, "position_ms": Self.milliseconds(position), "is_playing": isPlaying]
        fields["track"] = song.map(Self.fields)
        send("playback_action", fields)
    }

    private static func milliseconds(_ time: TimeInterval) -> Int { Int((max(0, time) * 1_000).rounded()) }

    private static func fields(of song: JamSong) -> [String: Any] {
        var fields: [String: Any] = ["id": song.id, "title": song.title, "artist": song.artist]
        fields["album"] = song.album
        fields["artwork_url"] = song.artworkURL?.absoluteString
        fields["duration_ms"] = song.duration.map(milliseconds)
        return fields
    }

    // MARK: From the room

    private func handle(_ message: JSONNode) {
        let payload = message["payload"]
        switch message["type"].string {
        case "room_created":
            guard let code = payload["room_code"].string, let id = payload["user_id"].string else { return }
            let name = payload["name"].string ?? seat?.name ?? ""
            enter(JamRoom(
                code: code, userID: id, hostID: id, isOpen: payload["room_mode"].string != "host_only", members: [JamMember(id: id, name: name)]
            ))
        case "sync_state":
            guard let code = payload["room_code"].string, let id = payload["user_id"].string else { return }
            let playback = payload["playback"]
            enter(JamRoom(
                code: code, name: payload["room_name"].string ?? "", userID: id,
                hostID: payload["host_id"].string ?? (payload["is_host"].bool ? id : ""), cohostID: payload["cohost_id"].string ?? "",
                isOpen: payload["room_mode"].string != "host_only", isStation: payload["radio"].bool,
                members: payload["participants"].array.compactMap(Self.member), upNext: playback["queue"].array.compactMap(Self.song)
            ))
            messages = payload["chat_history"].array.compactMap(Self.chat)
            follow(Self.song(playback["current_track"]).map { Self.place(playback, song: $0, isPlaying: playback["is_playing"].bool) })
        case "user_joined":
            guard let member = Self.member(payload) else { return }
            edit { room in
                room.members.removeAll { $0.id == member.id }
                room.members.append(member)
            }
        case "user_left":
            edit { room in room.members.removeAll { $0.id == payload["user_id"].string } }
        case "host_changed":
            let host = [payload["host_id"], payload["new_host_id"], payload["user_id"]].compactMap(\.string).first { !$0.isEmpty }
            edit { room in
                room.hostID = host ?? ""
                room.cohostID = payload["cohost_id"].string ?? ""
            }
        case "cohost_changed":
            edit { room in
                if let host = payload["host_id"].string, !host.isEmpty { room.hostID = host }
                room.cohostID = payload["cohost_id"].string ?? ""
            }
        case "room_mode_changed":
            edit { $0.isOpen = payload["room_mode"].string != "host_only" }
        case "queue_updated":
            edit { $0.upNext = payload["queue"].array.compactMap(Self.song) }
        case "chat_message":
            guard let message = Self.chat(payload) else { return }
            messages = (messages + [message]).suffix(Self.mostMessages)
        case "sync_playback":
            played(payload)
        case "error":
            refused(payload["message"].string ?? "The room didn't accept that.")
        default: break
        }
    }

    private func enter(_ room: JamRoom) {
        seat?.code = room.code
        seat?.isTaken = true
        retries = 0
        notice = nil
        follower.reset()
        sentQueue = []
        state = .active(room)
        player.allowsAutoplay = room.isMainHost
    }

    private func edit(_ change: (inout JamRoom) -> Void) {
        guard var room else { return }
        change(&room)
        state = .active(room)
        player.allowsAutoplay = room.isMainHost
    }

    private func follow(_ place: JamFollower.Place?) { follower.follow(place, keepsQueue: room?.isMainHost ?? false) }

    private func played(_ action: JSONNode) {
        guard let room, let song = Self.song(action["track"]) ?? follower.place?.song else { return }
        let isPlaying = switch action["action"].string {
        case "play": true
        case "pause": false
        case "seek": follower.place?.isPlaying ?? action["is_playing"].bool
        default: action["is_playing"].bool
        }
        let new = Self.place(action, song: song, isPlaying: isPlaying)
        action["from_user_id"].string == room.userID ? follower.confirm(new) : follow(new)
    }

    /// Counts from now: the server's position is only as old as the way here, which clocks that disagree would measure worse.
    private static func place(_ playback: JSONNode, song: JamSong, isPlaying: Bool) -> JamFollower.Place {
        .init(song: song, position: max(0, (playback["position_ms"].double ?? 0) / 1_000), isPlaying: isPlaying, date: .now)
    }

    private func refused(_ message: String) {
        guard let room else {
            hangUp()
            return state = .failed(message)
        }
        notice = message
        // The player has already done what the room didn't want.
        if room.canControl, let place = follower.place { follow(place) }
    }

    // MARK: Parsing

    private static func song(_ node: JSONNode) -> JamSong? {
        guard let title = node["title"].string, !title.isEmpty else { return nil }
        return JamSong(
            id: node["id"].string ?? "", title: title, artist: node["artist"].string ?? "", album: node["album"].string,
            artworkURL: node["artwork_url"].string.flatMap(URL.init(string:)),
            duration: node["duration_ms"].double.flatMap { $0 > 0 ? $0 / 1_000 : nil }
        )
    }

    private static func member(_ node: JSONNode) -> JamMember? {
        node["user_id"].string.map { JamMember(id: $0, name: node["name"].string ?? "") }
    }

    private static func chat(_ node: JSONNode) -> JamMessage? {
        guard let id = node["id"].string, let text = node["text"].string else { return nil }
        let quote = node["reply_to"]
        return JamMessage(
            id: id, senderID: node["user_id"].string ?? "", sender: node["user_name"].string ?? "", text: text,
            date: Date(timeIntervalSince1970: (node["timestamp"].double ?? 0) / 1_000),
            quote: quote["text"].string.map { "\(quote["user_name"].string ?? ""): \($0)" }
        )
    }
}
