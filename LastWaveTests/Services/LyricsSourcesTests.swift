import Foundation
import Testing
@testable import LastWave

struct LyricsFormatTests {
    @Test func ttmlWordsSyllablesAndVoices() {
        let lines = TTMLParser.lines(from: """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><head><metadata>\
        <ttm:agent type="person" xml:id="v1"><ttm:name type="full">Vocal 1</ttm:name></ttm:agent><ttm:agent type="person" xml:id="v2"/>\
        <ttm:agent type="group" xml:id="v3"/></metadata></head><body dur="3:21.570"><div>\
        <p begin="2:19.610" end="2:23.809" ttm:agent="v1"><span begin="2:19.610" end="2:19.899">long</span> <span begin="2:19.899" end="2:20.059">e</span>\
        <span begin="2:20.059" end="2:21.720">nough</span> <span ttm:role="x-bg"><span begin="2:21.720" end="2:22.154">(Back</span> \
        <span begin="2:22.154" end="2:23.809">home)</span></span><span ttm:role="x-translation">Nicht das</span></p>\
        <p begin="142.5" end="143" ttm:agent="v2"><span begin="142.5" end="143">Rock &amp; roll</span></p>\
        <p begin="143s" end="144s" ttm:agent="v3">Everybody <span>now</span></p></div></body></tt>
        """)
        #expect(lines.map(\.text) == ["long enough", "Back home", "Rock & roll", "Everybody now"])
        #expect(lines.map(\.role) == [.lead, .background, .duet, .lead])
        #expect(lines.map(\.id) == [0, 1, 2, 3])
        #expect(lines[0].words.map(\.joinsPrevious) == [false, false, true])
        #expect(abs(lines[0].start - 139.61) < 0.001 && abs(lines[1].start - 141.72) < 0.001)
        #expect(lines[3].words.isEmpty && lines[3].end == 144)
    }

    @Test func ttmlWithoutTimesOrWithDamage() {
        let plain = TTMLParser.lines(from: "<tt><body><div><p>One</p><p>Two</p></div></body></tt>")
        #expect(plain.map(\.text) == ["One", "Two"])
        #expect(Lyrics(plain, from: .appleMusic)?.sync == Lyrics.Sync.none)
        #expect(TTMLParser.lines(from: "no xml").isEmpty)
        #expect(Lyrics([], from: .appleMusic) == nil)
    }

    @Test func netEaseWords() {
        let lines = KaraokeFormat.yrc.lines(from: """
        [0,1000](0,1000,0) 作词 : Max Martin/Oscar Holter
        [1000,1000](1000,1000,0) 混音师 : Somebody

        [23550,120](23550,120,0)Yeah
        [27360,1290](27360,240,0)I've (27600,90,0)been (27690,360,0)try(28050,600,0)na (oh)
        """)
        #expect(lines.map(\.text) == ["Yeah", "I've been tryna (oh)"])
        #expect(lines[1].words.map(\.start) == [27.36, 27.6, 27.69, 28.05])
        #expect(lines[1].words.map(\.joinsPrevious) == [false, false, false, true])
    }

    @Test func qqWords() {
        let lines = LyricsSource.qqLines("""
        <?xml version="1.0"?><QrcInfos><LyricInfo LyricCount="1"><Lyric_1 LyricType="1" LyricContent="[ti:アイドル]
        [0,425]ア(0,38)イ(39,38)ドル(78,38) - (155,38)YOASOBI ((194,38)ヨ(233,38))(388,38)
        [426,115]词(426,38)：(465,38)Ayase "A"(504,38)
        [742,2503]無(742,175)敵(917,316)の(1233,170)
        [3610,900](3610,100)Say(3710,300) (4010,100)it(4110,400)
        "/></LyricInfo></QrcInfos>
        """)
        #expect(lines.map(\.text) == ["無敵の", "Say it"])
        #expect(lines[0].words.map(\.start) == [0.742, 0.917, 1.233])
        #expect(lines[1].words.map(\.joinsPrevious) == [false, false])
    }

    @Test func kugouFilesAreUnpacked() throws {
        let file = "a3JjMTjb6lmXhn6Jnn2+yCtYWLnxc1H/6wOkdmcG4Rx+0WeywN9x2dyc9spIqtZ1mkA3NUKTZaP8UXyWNzyj3Wf+pCVuESndIo0T0dwfZR327Vlcf2h030KaYO+Q/jGLzfaFwB7RyxddUDe/GJ8HDavoSAkeLf91cSV0bt4cNw=="
        let packed = try #require(Data(base64Encoded: file))
        let text = try #require(KaraokeFormat.unpackKRC(packed))
        let lines = KaraokeFormat.krc.lines(from: text)
        #expect(lines.map(\.text) == ["I've been"])
        #expect(lines[0].words.map(\.start) == [10, 10.5, 11])
        #expect(lines[0].end == 12)
        #expect(KaraokeFormat.unpackKRC(Data("something else".utf8)) == nil)
    }

    @Test func lyricsPlusSplitsBackingVocals() {
        let lines = LyricsSource.lyricsPlusLines(JSONNode(Data("""
        {"type":"Word","lyrics":[
          {"time":1000,"duration":2000,"text":"let you know (Back)","syllabus":[{"time":1000,"duration":300,"text":"let "},{"time":1300,"duration":200,"text":"you "},
            {"time":1500,"duration":100,"text":"kn"},{"time":1600,"duration":400,"text":"ow "},{"time":2000,"duration":900,"text":"(Back)","isBackground":true}],
            "element":{"singer":"v1"}},
          {"time":4000,"duration":1000,"text":"You too","syllabus":[],"element":{"singer":"v2"}}]}
        """.utf8)))
        #expect(lines.map(\.text) == ["let you know", "Back", "You too"])
        #expect(lines.map(\.role) == [.lead, .background, .duet])
        #expect(lines[2].words.isEmpty && lines[2].end == 5)
    }
}

struct LyricsChoiceTests {
    private let track = stubTrack("Song Name", by: "Artist", album: "Album", duration: 200)

    @Test func aSourceIsAskedForTheRightRecording() async throws {
        let server = ServiceStub { request in
            switch request.url?.path() {
            case "/api/search/get": .init(body: """
                {"result":{"songs":[{"id":1,"name":"Song Name (Live)","artists":[{"name":"Artist"}],"duration":200000},
                {"id":2,"name":"Song Name","artists":[{"name":"Artist"}],"duration":230000},{"id":3,"name":"Song Name","artists":[{"name":"Artist"}],"duration":201000}]}}
                """)
            case "/api/song/lyric": .init(body: #"{"yrc":{"lyric":""},"lrc":{"lyric":"[00:01.00]Right"}}"#)
            default: .init(status: 404)
            }
        }
        let lyrics = try await LyricsRepository(fetch: server.fetch, folder: temporaryFolder()).lyrics(for: track, from: .netEase)
        #expect(lyrics?.source == "NetEase" && lyrics?.lines.map(\.text) == ["Right"])
        #expect(server.requests(to: "/api/song/lyric").first?.url?.query()?.contains("id=3") == true)
    }

    @Test func missingSongsAreNotFailures() async throws {
        let server = ServiceStub { .init(status: $0.url?.host() == "lyrics-api.boidu.dev" ? 401 : 404) }
        let repository = LyricsRepository(fetch: server.fetch, folder: temporaryFolder())
        for source in LyricsSource.allCases where source != .youTubeMusic {
            #expect(try await repository.lyrics(for: track, from: source) == nil, "\(source)")
        }
    }

    @Test func aChoiceStaysUntilItIsTakenBack() async throws {
        let server = ServiceStub { $0.url?.path() == "/api/get" ? .init(body: #"{"syncedLyrics":"[00:01.00]Automatic"}"#) : .init(status: 404) }
        let folder = temporaryFolder()
        let repository = LyricsRepository(fetch: server.fetch, folder: folder)
        #expect(try await repository.lyrics(for: track)?.isChosen == false)
        await repository.choose(Lyrics([LyricLine(id: 0, text: "Mine", start: 1, end: 2)], from: .unison), for: track)
        for lyrics in [try await repository.lyrics(for: track), try await LyricsRepository(fetch: server.fetch, folder: folder).lyrics(for: track)] {
            #expect(lyrics?.lines.first?.text == "Mine" && lyrics?.isChosen == true)
        }
        await repository.choose(nil, for: track)
        #expect(try await repository.lyrics(for: track)?.lines.first?.text == "Automatic")
    }
}

struct LyricsTranslatorTests {
    private func lines(_ texts: String...) -> [LyricLine] {
        texts.enumerated().map { LyricLine(id: $0.offset, text: $0.element, start: 0, end: 0) }
    }

    /// Google's answer with `texts` in the place it puts translations or romanizations.
    private func google(_ texts: [String], _ language: String, column: Int = 0) -> ServiceStub.Answer {
        let text = texts.enumerated().map { ($0.offset == 0 ? "" : #"\n[# 000\#($0.offset)#]\n"#) + $0.element }.joined()
        let blanks = String(repeating: "null,", count: column)
        return .init(body: #"[[[\#(blanks)"\#(text)"]],null,"\#(language)"]"#)
    }

    private func form(_ request: URLRequest) -> String { String(decoding: request.httpBody ?? Data(), as: UTF8.self) }

    @Test func linesKeepTheirPlaces() async throws {
        let server = ServiceStub { _ in google(["Hallo", "OK!", "Welt"], "en") }
        let song = lines("Hello", "", "Ok", "World", "Hello")
        #expect(try await LyricsTranslator.translate(song, to: "de", server.fetch) == [0: "Hallo", 3: "Welt", 4: "Hallo"])
        #expect(server.requests(to: "/translate_a/single").count == 1)
    }

    @Test func aSongInTheRightLanguageIsLeftAlone() async throws {
        let server = ServiceStub { _ in google(["Hello"], "en") }
        await #expect(throws: LastWaveError.self) { try await LyricsTranslator.translate(lines("Hello"), to: "en", server.fetch) }
    }

    @Test func aLostMarkIsMadeUpFor() async throws {
        let server = ServiceStub { request in
            let form = form(request)
            return form.contains("One") && form.contains("Two") ? google(["Eins Zwei"], "en") : google([form.contains("One") ? "Eins" : "Zwei"], "en")
        }
        #expect(try await LyricsTranslator.translate(lines("One", "Two"), to: "de", server.fetch) == [0: "Eins", 1: "Zwei"])
    }

    @Test func hindiInLatinLettersIsSpelledFirst() async throws {
        let server = ServiceStub { request in
            let form = form(request)
            if form.contains("sl=en") { return google(["तेरा इश्क"], "en") }
            return form.contains("sl=hi") ? google(["Your love"], "hi") : google(["Tera ishq"], "hi")
        }
        #expect(try await LyricsTranslator.translate(lines("Tera ishq"), to: "en", server.fetch) == [0: "Your love"])
    }

    @Test func onlyOtherScriptsAreRomanized() async throws {
        let server = ServiceStub { _ in google(["Yoru ni kakeru"], "ja", column: 3) }
        var song = lines("夜に駆ける", "Café — déjà vu", "君の姿")
        song[2].romanized = "kimi no sugata"
        #expect(try await LyricsTranslator.romanize(song, server.fetch) == [0: "Yoru ni kakeru"])
        #expect(try await LyricsTranslator.romanize(lines("Plain words"), server.fetch).isEmpty)
        #expect(server.requests(to: "/").count == 1)
    }

    @Test func googlesNamesForLanguages() {
        #expect(LyricsLanguage.target("ja", device: "de-DE") == "ja")
        #expect(["en-GB", "zh-Hans-CN", "zh-TW", "he-IL", "nb-NO", "hi"].map { LyricsLanguage.target("", device: $0) } == ["en", "zh-CN", "zh-TW", "iw", "no", "hi"])
        #expect(LyricsLanguage.all.count > 90)
    }

    @Test func simpMusicRichSyncWords() {
        let lines = LyricsSource.richSyncLines("""
        [{"text":"Hello world","startTimeMs":1000,"endTimeMs":3000,"words":[
          {"text":"Hello","startTimeMs":1000,"endTimeMs":2000},
          {"text":"world","startTimeMs":2000,"endTimeMs":3000}]}]
        """)
        #expect(lines.map(\.text) == ["Hello world"])
        #expect(lines[0].words.map(\.start) == [1, 2])
        #expect(Lyrics(lines, from: .simpMusic)?.sync == Lyrics.Sync.word)
    }

    @Test func newProvidersStylesAndFontsExist() {
        #expect(LyricsSource.allCases.contains(.simpMusic))
        #expect(LyricsSource.allCases.contains(.lyricsOvh))
        #expect(LyricsPreferences.autoOrder.contains(.simpMusic))
        #expect(LyricsStyle.allCases.count == 7)
        #expect(WaveFontChoice.allCases.count == 12)
        #expect(DirectSourceMode.allCases.map(\.title) == ["Off", "Queue only", "Always"])
    }
}
