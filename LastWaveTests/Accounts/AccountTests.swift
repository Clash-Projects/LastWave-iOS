import Foundation
import Testing
@testable import LastWave

private let googleCookies = "SAPISID=SECRET/key; SID=sid-value; HSID=h"

struct CookieTextTests {
    @Test(arguments: [
        "Cookie: SAPISID=SECRET/key; SID=sid-value; HSID=h",
        googleCookies,
        "# Netscape HTTP Cookie File\n.youtube.com\tTRUE\t/\tTRUE\t0\tSAPISID\tSECRET/key\n#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t0\tSID\tsid-value\n.youtube.com\tTRUE\t/\tTRUE\t0\tHSID\th",
        #"[{"name":"SAPISID","value":"SECRET/key"},{"name":"SID","value":"\"sid-value\""},{"name":"HSID","value":"h"}]"#,
        #"{"cookies":[{"name":"SAPISID","value":"SECRET/key"},{"name":"SID","value":"sid-value"},{"name":"HSID","value":"h"}]}"#,
        #"{"SAPISID":"SECRET/key","SID":"sid-value","HSID":"h"}"#,
    ])
    func everyExportFormatIsRead(text: String) {
        #expect(CookieText.parse(text) == ["SAPISID": "SECRET/key", "SID": "sid-value", "HSID": "h"])
    }

    @Test func aPasteCannotAddHeaders() {
        #expect(CookieText.parse(#"{"SID":"a\r\nX-Evil: 1","HSID":"h"}"#) == ["HSID": "h"])
        #expect(CookieText.parse("no cookies here").isEmpty)
    }
}

struct YouTubeSessionTests {
    @Test func requestsAreSignedLikeTheSiteDoes() throws {
        var session = try #require(YouTubeSession(cookies: CookieText.parse(googleCookies)))
        session.pageID = "page"
        let headers = session.headers(origin: "https://music.youtube.com", now: Date(timeIntervalSince1970: 1_766_600_000))
        #expect(headers["Authorization"] == "SAPISIDHASH 1766600000_1e100e6136492c55e5a988cdaa2b599fc7741be1")
        #expect(headers["X-Goog-PageId"] == "page")
        #expect(headers["Cookie"]?.contains("SID=sid-value") == true)
    }

    @Test func halfASignInIsNoLogin() {
        #expect(YouTubeSession(cookies: ["SAPISID": "x"]) == nil)
        #expect(YouTubeSession(cookies: ["SID": "x"]) == nil)
    }

    @Test func onlyCallsWithASessionCarryIt() async throws {
        let session = try #require(YouTubeSession(cookies: CookieText.parse(googleCookies)))
        let fake = FakeYouTube(answer: { _ in (200, Data("{}".utf8)) })
        let tube = fake.tube
        _ = try await tube.post("browse", [:])
        _ = try await tube.post("browse", [:], session: session)
        let calls = await fake.calls.filter { $0.url?.lastPathComponent == "browse" }
        #expect(calls.map { $0.value(forHTTPHeaderField: "Authorization") != nil } == [false, true])
        #expect(calls.first?.value(forHTTPHeaderField: "Cookie")?.contains("SAPISID") == false)
        #expect(calls.last?.value(forHTTPHeaderField: "Cookie")?.contains("SOCS=") == true)
    }

    @Test func channelsAreReadFromTheSwitcher() throws {
        let session = try #require(YouTubeSession(cookies: CookieText.parse(googleCookies)))
        let page = JSONNode(Data(#"""
            {"data":[{"accountItem":{"accountName":{"simpleText":"Own"},"isSelected":true,
            "serviceEndpoint":{"tokens":[{"accountSigninToken":{"signinUrl":"/signin?authuser=0&next=x"}}]}}},
            {"accountItem":{"accountName":{"simpleText":"Brand"},"channelHandle":{"simpleText":"@brand"},
            "serviceEndpoint":{"tokens":[{"accountSigninToken":{"signinUrl":"/signin?authuser=1&pageid=42"}},{"pageIdToken":{"pageId":"42"}}]}}}]}
            """#.utf8))
        let channels = YouTubeLibrary.channels(in: page, session: session)
        #expect(channels.map(\.name) == ["Own", "Brand"])
        #expect(channels.map(\.pageID) == [nil, "42"])
        #expect(channels.map(\.userIndex) == [0, 1])
        #expect(channels.map(\.isActive) == [true, false])
    }
}

private let bearer = String(repeating: "t", count: 120)
private let playerScript = #"""
    x={secret:'old',version:3},y={secret:"k7'x\"Q9z,Lm",version:12};
    new l("libraryV3","query","\#(String(repeating: "a", count: 64))",null),new l("fetchPlaylist","query","\#(String(repeating: "b", count: 64))",null)
    """#

/// Spotify with one playlist of `songs` songs. Its phone address may know no Canvas.
private func spotify(songs: Int = 3, isAnonymous: Bool = false, phoneHasCanvas: Bool = true) -> ServiceStub {
    ServiceStub { request in
        let url = try #require(request.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func query(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        switch (url.host() ?? "", url.path()) {
        case ("open.spotify.com", "/"): return .init(body: #"<script src="https://open.spotifycdn.com/cdn/build/web-player/web-player.1a.js">"#)
        case ("open.spotifycdn.com", _): return .init(body: playerScript)
        case (_, "/api/server-time"): return .init(body: #"{"serverTime":1766600000}"#)
        case (_, "/api/token"):
            #expect(request.value(forHTTPHeaderField: "Cookie") == "sp_dc=cookie")
            #expect(query("totpVer") == "12" && query("totpServer") == "028076")
            return .init(body: #"{"accessToken":"\#(bearer)","isAnonymous":\#(isAnonymous),"accessTokenExpirationTimestampMs":99999999999999}"#)
        case ("clienttoken.spotify.com", _): return .init(body: #"{"granted_token":{"token":"client","expires_after_seconds":3600}}"#)
        case ("spclient.wg.spotify.com", "/canvaz-cache/v0/canvases"):
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(bearer)")
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/protobuf")
            #expect(request.httpBody == Data("\n\u{11}\n\u{0F}spotify:track:1\n\u{11}\n\u{0F}spotify:track:4".utf8))
            return .init(body: phoneHasCanvas ? "\nA\n\u{2}id\u{12}+https://canvaz.scdn.co/upload/a/b_1.cnvs.mp4*\u{F}spotify:track:1" : "\u{10}\u{3}")
        case ("api-partner.spotify.com", "/pathfinder/v2/query"):
            #expect(JSONNode(request.httpBody ?? Data())["variables", "trackUri"].string == "spotify:track:1")
            return .init(body: #"{"data":{"trackUnion":{"canvas":{"type":"VIDEO","url":"https://canvaz.scdn.co/web.cnvs.mp4"}}}}"#)
        case ("api-partner.spotify.com", _):
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(bearer)")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            let offset = JSONNode(Data(query("variables").utf8))["offset"].int ?? 0
            switch query("operationName") {
            case "profileAttributes": return .init(body: #"{"data":{"me":{"profile":{"name":"Listener"}}}}"#)
            case "searchTracks":
                func hit(_ title: String, _ album: String, _ id: Int) -> String {
                    #"{"item":{"data":{"uri":"spotify:track:\#(id)","name":"\#(title)","duration":{"totalMilliseconds":200040},"artists":{"items":[{"profile":{"name":"Artist"}}]},"albumOfTrack":{"name":"\#(album)"}}}}"#
                }
                // The first one is how another search of Spotify's answers: without names.
                let hits = [#"{"item":{"data":{"uri":"spotify:track:9"}}}"#, hit("Other Tune", "Album", 2), hit("Song (Remix)", "Album", 3), hit("Song", "Album", 1), hit("Song", "Summer", 4)]
                return .init(body: #"{"data":{"searchV2":{"tracksV2":{"items":[\#(hits.joined(separator: ","))]}}}}"#)
            case "libraryV3":
                return .init(body: #"""
                    {"data":{"me":{"libraryV3":{"totalCount":2,"items":[
                    {"item":{"data":{"__typename":"Playlist","uri":"spotify:playlist:abc","name":"Mine","ownerV2":{"data":{"name":"Me"}}}}},
                    {"item":{"data":{"__typename":"Folder","uri":"spotify:user:x:folder:1","name":"Folder"}}}]}}}}
                    """#)
            default:
                let rows = (offset..<min(offset + 100, songs)).map {
                    #"{"itemV2":{"data":{"name":"Song \#($0)","trackDuration":{"totalMilliseconds":200500},"artists":{"items":[{"profile":{"name":"A"}},{"profile":{"name":"B"}}]},"albumOfTrack":{"name":"Album"}}}}"#
                }
                return .init(body: #"{"data":{"playlistV2":{"name":"Mine","content":{"totalCount":\#(songs),"items":[\#(rows.joined(separator: ","))]}}}}"#)
            }
        default: return .init(status: 404)
        }
    }
}

struct SpotifyClientTests {
    @Test func theNewestSecretAndCodesAreFound() throws {
        let player = try #require(SpotifyClient.player(in: Data(playerScript.utf8)))
        #expect(player.secret == #"k7'x"Q9z,Lm"#)
        #expect(player.secretVersion == 12)
        #expect(player.queries == ["libraryV3": String(repeating: "a", count: 64), "fetchPlaylist": String(repeating: "b", count: 64)])
        #expect(SpotifyClient.oneTimeCode(secret: player.secret, at: Date(timeIntervalSince1970: 1_766_600_000)) == "028076")
    }

    @Test func longPlaylistsAreReadToTheEnd() async throws {
        let server = spotify(songs: 230)
        let client = SpotifyClient(cookie: "cookie", fetch: server.fetch, sleep: { _ in })
        #expect(try await client.playlists().map(\.id) == ["abc"])
        let list = try await client.playlist(id: "abc")
        #expect(list.title == "Mine")
        #expect(list.rows.count == 230)
        #expect(list.rows.last == ImportedRow(title: "Song 229", artist: "A, B", album: "Album", duration: 200.5))
        // One sign-in serves all requests.
        #expect(server.requests(to: "/api/token").count == 1)
    }

    @Test(arguments: [(true, "https://canvaz.scdn.co/upload/a/b_1.cnvs.mp4"), (false, "https://canvaz.scdn.co/web.cnvs.mp4")])
    func theCanvasOfTheRightSongIsFound(phoneHasCanvas: Bool, address: String) async throws {
        let client = SpotifyClient(cookie: "cookie", fetch: spotify(phoneHasCanvas: phoneHasCanvas).fetch, sleep: { _ in })
        let song = SongIdentity(stubTrack("Song", by: "Artist", album: "Album", duration: 200))
        #expect(try await client.canvas(for: song) == CanvasLoop(url: try #require(URL(string: address)), isTall: true))
    }

    @Test func aDeadCookieCountsAsSignedOut() async {
        let client = SpotifyClient(cookie: "cookie", fetch: spotify(isAnonymous: true).fetch, sleep: { _ in })
        await #expect(throws: LastWaveError.http(status: 401)) { try await client.account() }
    }
}

/// Keeps a secret in memory.
func memoryStorage() -> SecretStorage {
    final class Box: Sendable { let data = Mutex<Data?>(nil) }
    let box = Box()
    return SecretStorage(load: { box.data.withLock { $0 } }, save: { new in box.data.withLock { $0 = new } })
}

@MainActor
struct AccountStoreTests {
    private func makeStore(_ storage: SecretStorage, songs: Int = 3) -> AccountStore {
        AccountStore(storage: storage, tube: FakeAccount().tube) { _ in SpotifyClient(cookie: "cookie", fetch: spotify(songs: songs).fetch, sleep: { _ in }) }
    }

    @Test func loginsSurviveARelaunchAndADisconnectForgetsThem() async throws {
        let storage = memoryStorage()
        let first = makeStore(storage)
        try await first.connect(.youTube, cookies: googleCookies)
        try await first.connect(.spotify, cookies: "sp_dc=cookie")
        #expect(first.accounts.map(\.name) == ["Tester", "Listener"])
        #expect(first.session.current != nil)

        let second = makeStore(storage)
        #expect(second.accounts == first.accounts)
        #expect(try await second.songs(of: .spotify, playlist: "abc").rows.count == 3)
        second.disconnect(.youTube)
        second.disconnect(.spotify)
        #expect(second.session.current == nil)
        let left = try #require(try storage.load())
        #expect(!String(decoding: left, as: UTF8.self).contains("cookie"))
        #expect(!String(decoding: left, as: UTF8.self).contains("SAPISID"))
        #expect(makeStore(storage).accounts.isEmpty)
    }

    @Test func uselessCookiesAreTurnedAway() async {
        let store = makeStore(memoryStorage())
        await #expect(throws: LastWaveError.self) { try await store.connect(.youTube, cookies: "PREF=1") }
        await #expect(throws: LastWaveError.self) { try await store.connect(.spotify, cookies: "sp_t=1") }
        #expect(store.accounts.isEmpty)
    }
}
