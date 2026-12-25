import Foundation
import Testing
@testable import LastWave

private func token(expiring date: Date, name: String = "x") -> String {
    let claims = Data(#"{"iss":"\#(name)","exp":\#(Int(date.timeIntervalSince1970))}"#.utf8).base64EncodedString()
        .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    return "eyJhbGciOiJFUzI1NiJ9.\(claims).signature_-1"
}

/// Apple Music with one song on two editions of an album, of which the second has a loop.
private func apple() -> ServiceStub {
    ServiceStub { request in
        let url = try #require(request.url)
        switch url.path() {
        case "/us/new": return .init(body: #"<script src="/assets/index~Ab_1-x.js"></script>"#)
        case "/assets/index~Ab_1-x.js": return .init(body: "a='\(token(expiring: .distantPast))',b='\(token(expiring: .now.addingTimeInterval(9_000), name: "new"))'")
        case "/v1/catalog/us/search":
            #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer eyJ") == true)
            func hit(_ title: String, _ album: String, _ id: Int) -> String {
                #"{"attributes":{"name":"\#(title)","artistName":"Artist","albumName":"\#(album)","durationInMillis":200000,"url":"https://music.apple.com/us/album/x/\#(id)?i=9"}}"#
            }
            let hits = [hit("Song", "Album", 1), hit("Song", "Hits (DJ Mix)", 3), hit("Other Tune", "Album", 4), hit("Song", "Album (Deluxe)", 2)]
            return .init(body: #"{"results":{"songs":{"data":[\#(hits.joined(separator: ","))]}}}"#)
        case "/v1/catalog/us/albums/2":
            return .init(body: #"{"data":[{"attributes":{"editorialVideo":{"motionSquareVideo1x1":{"video":"https://mvod.itunes.apple.com/a.m3u8"}}}}]}"#)
        case "/v1/catalog/us/albums/1": return .init(body: #"{"data":[{"attributes":{}}]}"#)
        default: return .init(status: 404)
        }
    }
}

struct CanvasTests {
    private let song = stubTrack("Song", by: "Artist", album: "Album", duration: 200)

    @Test func theLoopOfTheRightSongIsFoundOnce() async throws {
        let server = apple()
        let repository = CanvasRepository(spotify: { nil }, fetch: server.fetch, region: "US")
        let loop = await repository.canvas(for: song)
        #expect(loop == CanvasLoop(url: try #require(URL(string: "https://mvod.itunes.apple.com/a.m3u8")), isTall: false))
        #expect(server.requests(to: "/albums/3").isEmpty && server.requests(to: "/albums/4").isEmpty)
        #expect(await repository.canvas(for: song) == loop)
        #expect(server.requests(to: "/search").count == 1)
        #expect(server.requests(to: "/us/new").count == 1)
    }

    @Test func albumsAreReadFromLinks() {
        #expect(AppleMotionArtwork.albumID(in: "https://music.apple.com/us/album/after-hours/1505683705?i=1") == "1505683705")
        #expect(AppleMotionArtwork.albumID(in: "https://music.apple.com/us/playlist/x/pl.123") == nil)
    }

    @Test func aSmallFileServesWhereThereIsNoHLS() async throws {
        let answer = #"""
            {"streamingData":{"expiresInSeconds":"9000","formats":[
            {"itag":18,"mimeType":"video/mp4; codecs=\"avc1, mp4a.40.2\"","url":"https://r1.googlevideo.com/v?expire=99999999999"}]}}
            """#
        let fake = FakeYouTube(answer: { _ in (200, Data(answer.utf8)) })
        let resolver = YouTubeStreamResolver(tube: fake.tube)
        #expect(try await resolver.video(id: "dQw4w9WgXcQ").url.host() == "r1.googlevideo.com")
        await #expect(throws: LastWaveError.self) { try await resolver.video(id: "nonsense") }
    }
}
