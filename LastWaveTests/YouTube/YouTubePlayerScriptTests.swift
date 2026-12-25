import Foundation
import Testing
@testable import LastWave

struct YouTubePlayerScriptTests {
    /// The shape of YouTube's script around the places that matter, at a believable size.
    static let source = Data(("""
    var _yt_player={};(function(g){var window=this;/*\(String(repeating: "x", count: 100_000))*/
    var config={signatureTimestamp:20802};
    var uj=function(a,b,c){return c.split("").reverse().join("")};var dec=function(a,b,c){return c};
    g.oC=function(address,flag){this.address=address};
    g.oC.prototype.get=function(name){return "paced-"+this.address.split(name+"=")[1]};g.oC.prototype.set=function(){};
    g.ask=function(url,s){var k=new g.oC(url,!0);k.set("alr","yes");s&&(s=uj(2,5961,dec(4,7,s)),k.set("sig",s));return k};
    document.body.appendChild(document.createElement("div"));
    })(_yt_player);
    """).utf8)

    private func script(_ source: Data = source) -> YouTubePlayerScript {
        let transport = HTTPTransport(
            data: { request in
                let url = try #require(request.url)
                return (source, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
            },
            probe: { _ in throw URLError(.badURL) }
        )
        return YouTubePlayerScript(transport: transport, folder: Fixture.temporaryFolder())
    }

    private let path = "/s/player/abc/player.vflset/en_US/base.js"
    private let plain = "https://r1.googlevideo.com/videoplayback?expire=1&n=abcdefgh"

    @Test func opensBothLocks() async throws {
        let script = script()
        #expect(try await script.timestamp(at: path) == 20_802)
        #expect(try await script.open(url: plain, cipher: nil, at: path).query() == "expire=1&n=paced-abcdefgh")
        let cipher = "s=AB%3DCD%2BEF&sp=sig&url=" + "https%3A%2F%2Fr1.googlevideo.com%2Fvideoplayback%3Fexpire%3D1%26n%3Dabcdefgh"
        #expect(try await script.open(url: nil, cipher: cipher, at: path).query() == "expire=1&n=paced-abcdefgh&sig=FE%2BDC%3DBA")
    }

    @Test func refusesOtherHostsAndScripts() async {
        let script = script()
        await #expect(throws: LastWaveError.self) { try await script.open(url: "https://example.com/videoplayback?n=abcdefgh", cipher: nil, at: path) }
        for path in ["//example.com/s/player/a/base.js", "/s/player/../../evil.js", "/watch"] {
            await #expect(throws: LastWaveError.self) { try await script.timestamp(at: path) }
        }
    }

    @Test func saysSoWhenTheScriptHasChanged() async {
        let script = script(Data(String(repeating: "x", count: 200_000).utf8))
        await #expect(throws: LastWaveError.self) { try await script.timestamp(at: path) }
    }
}
