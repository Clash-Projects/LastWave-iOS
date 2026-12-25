import AVFoundation
import Testing
@testable import LastWave

/// Plays the server.
private final class FakeRoom: Sendable {
    private struct Line { var continuation: AsyncStream<String>.Continuation }
    private let lines = Mutex<[Line]>([])
    private let sent = Mutex<[String]>([])

    var connections: Int { lines.withLock { $0.count } }

    var connect: @Sendable () -> JamSocket {
        { [self] in
            let (stream, continuation) = AsyncStream<String>.makeStream()
            lines.withLock { $0.append(Line(continuation: continuation)) }
            return JamSocket(
                send: { text in self.sent.withLock { $0.append(text) } },
                receive: {
                    for await text in stream { return text }
                    throw URLError(.networkConnectionLost)
                },
                close: { continuation.finish() }
            )
        }
    }

    func say(_ text: String) { lines.withLock { _ = $0.last?.continuation.yield(text) } }
    func hangUp() { lines.withLock { $0.last?.continuation.finish() } }

    func messages(_ type: String) -> [JSONNode] {
        sent.withLock { $0 }.map { JSONNode(Data($0.utf8)) }.filter { $0["type"].string == type }.map { $0["payload"] }
    }
}

@MainActor
struct JamTests {
    private let room = FakeRoom()
    private let player = DemoPlayer()

    private static let song = #"{"id":"dQw4w9WgXcQ","title":"Test Song","artist":"Tester","duration_ms":200000}"#

    private func makeSession() -> JamSession { JamSession(player: player, catalog: DemoCatalog(), connect: room.connect) }

    private func welcome(mode: String = "collaborative") -> String {
        #"{"type":"sync_state","payload":{"room_code":"BLMQU6","user_id":"me","is_host":false,"host_id":"host","cohost_id":"","room_mode":""# + mode
            + #"","playback":{"current_track":"# + Self.song + #","position_ms":20000,"is_playing":true,"queue":[]},"#
            + #""participants":[{"user_id":"host","name":"Theo"},{"user_id":"me","name":"Mira"}],"chat_history":[]}}"#
    }

    private func action(_ name: String, at position: Int, isPlaying: Bool, from user: String = "host") -> String {
        #"{"type":"sync_playback","payload":{"action":""# + name + #"","from_user_id":""# + user + #"","track":"# + Self.song
            + #","position_ms":\#(position),"is_playing":\#(isPlaying)}}"#
    }

    @Test(arguments: [
        ("blmqu6", "BLMQU6"), (" BLMQU6 \n", "BLMQU6"), ("https://jam.clashgram.org/?code=BLMQU6", "BLMQU6"), ("lastwave://jam?code=blmqu6&x=1", "BLMQU6"),
        ("", ""),
    ])
    func readsCodes(text: String, code: String) { #expect(JamLink.code(in: text) == code) }

    @Test func aGuestHearsWhatTheRoomPlays() async throws {
        let session = makeSession()
        session.join("https://jam.clashgram.org/?code=blmqu6", as: " Mira ")
        let hello = try #require(room.messages("join_room").first)
        #expect(hello["room_code"].string == "BLMQU6")
        #expect(hello["name"].string == "Mira")
        room.say(welcome())
        #expect(await becomesTrue { player.current?.id == "dQw4w9WgXcQ" })
        #expect(session.room?.members.count == 2)
        #expect(session.room?.canControl == true)
        #expect(player.isPlaying)
        #expect(abs(player.position - 20) < 1)
        // Only the host's player adds songs by itself.
        #expect(!player.allowsAutoplay)
        #expect(player.staysAwake)

        room.say(action("pause", at: 30_000, isPlaying: false))
        #expect(await becomesTrue { player.state == .paused })
        #expect(player.position == 30)
        // What the room did must not be sent back to it.
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(room.messages("playback_action").isEmpty)

        player.resume()
        #expect(await becomesTrue { room.messages("playback_action").count == 1 })
        #expect(room.messages("playback_action").first?["action"].string == "play")

        session.leave()
        #expect(session.state == .idle)
        #expect(player.allowsAutoplay && !player.staysAwake)
        #expect(room.messages("leave_room").count == 1)
    }

    @Test func aRefusedChangeIsUndone() async throws {
        let session = makeSession()
        session.join("BLMQU6", as: "Mira")
        room.say(welcome())
        #expect(await becomesTrue { player.current?.id == "dQw4w9WgXcQ" })
        player.pause()
        #expect(await becomesTrue { !room.messages("playback_action").isEmpty })
        room.say(#"{"type":"error","payload":{"code":"rate_limited","message":"Slow down"}}"#)
        #expect(await becomesTrue { player.isPlaying })
        #expect(session.notice == "Slow down")
        #expect(session.room != nil)
        session.leave()
    }

    @Test func theHostBringsMusicAlong() async throws {
        let session = makeSession()
        session.start(as: "", isOpen: false)
        #expect(room.messages("create_room").first?["room_mode"].string == "host_only")
        room.say(#"{"type":"room_created","payload":{"is_host":true,"name":"Host","room_code":"BLMQU6","room_mode":"host_only","user_id":"me"}}"#)
        #expect(await becomesTrue { !room.messages("playback_action").isEmpty })
        let action = try #require(room.messages("playback_action").first)
        #expect(action["action"].string == "change_track")
        #expect(action["track", "title"].string == player.current?.title)
        #expect(action["position_ms"].int == 14_200)
        #expect(room.messages("queue_update").first?["queue"].array.count == 5)
        #expect(player.allowsAutoplay)
        session.leave()
    }

    @Test func comesBackAfterALostConnection() async {
        let session = makeSession()
        session.join("BLMQU6", as: "Mira")
        room.say(welcome())
        #expect(await becomesTrue { session.room != nil })
        room.hangUp()
        #expect(await becomesTrue { room.connections == 2 })
        #expect(room.messages("join_room").count == 2)
        // Between the two lines the phone must not fall asleep.
        #expect(player.staysAwake)
        session.leave()
    }

    @Test func comesBackAfterThePhoneWasAsleep() async {
        @MainActor final class Clock { var now = Date.now }
        let clock = Clock()
        let session = JamSession(player: player, catalog: DemoCatalog(), connect: room.connect, now: { clock.now })
        session.join("BLMQU6", as: "Mira")
        room.say(welcome())
        #expect(await becomesTrue { session.room != nil })
        clock.now += 300
        // The old line looks fine, but nobody is at its other end any more.
        #expect(await becomesTrue { room.connections == 2 })
        room.say(welcome())
        #expect(await becomesTrue { session.room != nil })
        #expect(room.messages("join_room").count == 2)
        session.leave()
    }

    @Test func silenceIsASound() throws {
        let sound = try AVAudioPlayer(data: SystemControls.silentSecond)
        #expect(abs(sound.duration - 1) < 0.01)
    }

    @Test func saysWhyJoiningFailed() async {
        let session = makeSession()
        session.join("NOPE99", as: "Mira")
        room.say(#"{"type":"error","payload":{"code":"room_not_found","message":"Room NOPE99 does not exist or has expired"}}"#)
        #expect(await becomesTrue { session.state == .failed("Room NOPE99 does not exist or has expired") })
        // Public rooms need a name.
        session.join("INDIA", as: "")
        guard case .failed = session.state else { Issue.record("joined without a name"); return }
        #expect(room.connections == 1)
    }

    // MARK: Follower

    private func guest(isOpen: Bool = true, isStation: Bool = false) -> JamRoom {
        JamRoom(code: "A", userID: "me", hostID: "host", isOpen: isOpen, isStation: isStation)
    }

    @Test func onlyTheHostAnnouncesTheNextSong() throws {
        let follower = JamFollower(player: player, catalog: DemoCatalog())
        let start = Date.now
        player.seek(to: player.duration - 3)
        _ = follower.changes(in: guest(), now: start)
        player.next()
        #expect(follower.changes(in: guest(), now: start + 0.5).isEmpty)
        // A skip in the middle is a choice.
        player.seek(to: 20)
        _ = follower.changes(in: guest(), now: start + 1)
        player.next()
        guard case .song(let song, _, true) = follower.changes(in: guest(), now: start + 1.5).first else { Issue.record("no song"); return }
        #expect(song.id == player.current?.id)
    }

    @Test func stationsUndoPausing() {
        let follower = JamFollower(player: player, catalog: DemoCatalog())
        let song = JamSong(id: "dQw4w9WgXcQ", title: "Test Song", artist: "Tester", duration: 200)
        let start = Date.now
        follower.follow(.init(song: song, position: 50, isPlaying: true, date: start), keepsQueue: false, now: start)
        let station = guest(isStation: true)
        #expect(follower.changes(in: station, now: start + 0.5).isEmpty)
        player.pause()
        #expect(follower.changes(in: station, now: start + 10).isEmpty)
        #expect(player.isPlaying)
        #expect(player.position == 60)
    }
}
