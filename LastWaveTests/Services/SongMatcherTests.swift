import Foundation
import Testing
@testable import LastWave

struct SongMatcherTests {
    /// IDs of the accepted hits; nil when the language is ambiguous.
    private func matches(_ hits: String, for title: String, by artist: String, album: String, duration: Double) throws -> [String]? {
        let tracks = AddonTrack.list(from: try addonJSON("[\(hits)]"))
        let song = SongIdentity(title: title, artist: artist, album: album, duration: duration)
        return SongMatcher.matches(for: song, in: tracks, preferringAtmos: false)?.map(\.id)
    }

    @Test func otherKindsOfRecordingAreRefused() throws {
        let hits = """
        {"id":"1","title":"Shape of You","artist":"Ed Sheeran","album":"Shape of You (Instrumental)","duration":233},
        {"id":"2","title":"Shape of You (A Cappella)","artist":"Ed Sheeran","album":"÷","duration":233},
        {"id":"3","title":"Shape of You (8D Audio)","artist":"Ed Sheeran","album":"÷","duration":233},
        {"id":"4","title":"Shape of You (Off Vocal)","artist":"Ed Sheeran","album":"÷","duration":233},
        {"id":"5","title":"Shape of You","artist":"Ed Sheeran Karaoke","album":"÷","duration":233},
        {"id":"6","title":"Shape of You (Sped Up)","artist":"Ed Sheeran","album":"÷","duration":200},
        {"id":"7","title":"Shape of You (Galantis Remix)","artist":"Ed Sheeran","album":"÷","duration":233},
        {"id":"8","title":"Shape of You","artist":"Someone Else","album":"Hits","duration":233}
        """
        #expect(try matches(hits, for: "Shape of You", by: "Ed Sheeran", album: "÷", duration: 233) == [])
    }

    @Test func theFullSongBeatsStrippedVersions() throws {
        let hits = """
        {"id":"11","title":"Blinding Lights","artist":"The Weeknd","album":"After Hours (Instrumentals)","duration":200},
        {"id":"12","title":"Blinding Lights","artist":"The Weeknd","album":"After Hours (Slowed + Reverb)","duration":200},
        {"id":"13","title":"Blinding Lights","artist":"The Weeknd","album":"After Hours","duration":200}
        """
        #expect(try matches(hits, for: "Blinding Lights", by: "The Weeknd", album: "After Hours", duration: 200) == ["13"])
    }

    /// As a real addon answers. Only the album has it in hi-res.
    @Test func aSingleAlsoMatchesItsAlbum() throws {
        let hits = """
        {"id":"album","title":"Shape of You","artist":"Ed Sheeran","album":"÷ (Deluxe)","duration":234},
        {"id":"lullaby","title":"Shape of You","artist":"Ed Sheeran","album":"Lullaby Renditions of Ed Sheeran","duration":220},
        {"id":"live","title":"Shape of You (Live)","artist":"Ed Sheeran","album":"Tour Collection: Live","duration":286},
        {"id":"single","title":"Shape Of You [Explicit]","artist":"Ed Sheeran","album":"Shape Of You [Explicit]","duration":233}
        """
        #expect(try matches(hits, for: "Shape of You", by: "Ed Sheeran", album: "Shape of You", duration: 234) == ["single", "album"])
    }

    @Test func aRemixNeedsTheSameRemixer() throws {
        let hits = """
        {"id":"1","title":"Meditation (Crazy We R Remix)","artist":"Le Son Vert","duration":300},
        {"id":"2","title":"Meditation (Other Person Remix)","artist":"Le Son Vert","duration":300},
        {"id":"3","title":"Meditation","artist":"Le Son Vert","duration":300}
        """
        #expect(try matches(hits, for: "Meditation - Crazy We R Remix", by: "Le Son Vert", album: "", duration: 300) == ["1"])
    }

    private static let devara = [
        #"{"id":"1","title":"Ayudha Pooja","artist":"Kaala Bhairava","album":"Devara Part 1 (Hindi)","duration":180}"#,
        #"{"id":"2","title":"Ayudha Pooja (From \"Devara Part 1 - Telugu\")","artist":"Kaala Bhairava","album":"Ayudha Pooja","duration":180}"#,
        #"{"id":"3","title":"Ayudha Pooja (Telugu)","artist":"Kaala Bhairava","album":"Devara Part 1","duration":180}"#,
        #"{"id":"4","title":"Ayudha Pooja","artist":"Kaala Bhairava","album":"Devara Part 1 Telugu","duration":180}"#,
        #"{"id":"5","title":"Ayudha Pooja","artist":"Kaala Bhairava","album":"Devara Part 1","duration":180}"#,
    ]

    /// Same rules as the Kotlin app's `AddonLanguageMismatchTest`. An empty expectation means "refused", by either road.
    @Test(arguments: [
        ([0, 1], "Devara Part 1", []),
        ([0], "Devara Part 1", []),
        ([4, 0], "Devara Part 1", []),
        ([4, 3], "Devara Part 1", ["5"]),
        ([0, 2], "Devara Part 1 (Telugu)", ["3"]),
        ([0, 3], "Devara Part 1 (Telugu)", ["4"]),
        ([4], "Devara Part 1", ["5"]),
    ] as [([Int], String, [String])])
    func languagesAreNeverGuessed(hits: [Int], album: String, expected: [String]) throws {
        let list = hits.map { Self.devara[$0] }.joined(separator: ",")
        #expect(try matches(list, for: "Ayudha Pooja", by: "Kaala Bhairava", album: album, duration: 180) ?? [] == expected)
    }

    @Test func lengthsMustBeClose() throws {
        let hit = #"{"id":"1","title":"Song Name","artist":"Artist","duration":300}"#
        #expect(try matches(hit, for: "Song Name", by: "Artist", album: "", duration: 340) == ["1"])
        #expect(try matches(hit, for: "Song Name", by: "Artist", album: "", duration: 400) == [])
    }

    @Test(arguments: [
        ("Vaaroon Forever (Official Video) | Mirzapur The Movie | Shreya Ghoshal | Romy | Anand B | Ginny D", "Anand Bhaskar", "vaaroon forever"),
        ("Dil Ho Tum (Visualizer) |  Rishi Kumar | @hansikaapareek | @AnuragMishramusic | Hindi Love song", "Rishi Kumar", "dil ho tum"),
        ("Pesamale - Official Music Video Song | Siri Xander | Arra Aria Khayal |Tamil Indie Pop", "Siri Xander", "pesamale"),
        ("The Revolutionaries: Maahiya (Song) | Rohit Saraf,Pratibha Ranta| Akashdeep,Tushar Joshi,Neeti Mohan", "Neeti Mohan", "maahiya"),
        ("Full Video: Kesariya | Brahmastra | Ranbir Kapoor | Alia Bhatt | Pritam | Arijit Singh", "Arijit Singh", "kesariya"),
        ("Arijit Singh: Tum Hi Ho | Aashiqui 2 | Lyrical Video", "Arijit Singh", "tum hi ho"),
        ("Heeriye (Official Video) Jasleen Royal ft Arijit Singh | Dulquer Salmaan | Aditya Sharma |Taani Tanvir", "Jasleen Royal", "heeriye"),
        ("KARAN AUJLA - SOFTLY (Official Video) | Making Memories | Latest Punjabi Songs 2023", "Karan Aujla", "softly"),
        ("Chaleya (Hindi) | Jawan | Shah Rukh Khan | Nayanthara | Atlee | Anirudh | Arijit S, Shilpa R | Kumaar", "Arijit Singh", "chaleya hindi"),
        ("Arijit Singh | Kesariya", "Arijit Singh", "kesariya"),
        ("Kesariya | Remix", "Arijit Singh", "kesariya remix"),
        ("Animal - Arjan Vailly", "Bhupinder Babbal", "arjan vailly"),
        ("I'm a Believer - 2006 Remaster", "The Monkees", "im a believer"),
        ("Here Comes The Sun - Remastered 2009", "The Beatles", "here comes the sun"),
    ])
    func videoTitlesAreReadAsTheSong(title: String, artist: String, expected: String) {
        let parts = SongMatcher.parse(title, artist: artist)
        #expect((parts.words + parts.versions.sorted()).joined(separator: " ") == expected)
    }

    @Test(arguments: [
        ("Help! - Remastered 2009", "The Beatles", "Help! (Remastered 2009)"),
        ("Fleurs Fanées - Version acoustique", "Candice", "Fleurs Fanées (Version Acoustique)"),
        ("Le téléphone céllulaire - Ne m'appelle plus", "Les clopes", "Le téléphone céllulaire (Ne m'appelle plus)"),
        ("Arijit Singh - Kesariya", "Arijit Singh", "Kesariya"),
    ])
    func dashTagsMatchBracketedOnes(title: String, artist: String, found: String) {
        #expect(SongMatcher.score(SongIdentity(title: found, artist: artist), for: SongIdentity(title: title, artist: artist)) != nil)
    }

    @Test func anAlbumNamedAfterTheSongProvesNothing() {
        func shares(_ title: String, _ album: String, _ otherAlbum: String) -> Bool {
            SongMatcher.sharesContext(SongMatcher.parse(title), SongMatcher.parse(title), album: album, foundAlbum: otherAlbum)
        }
        #expect(!shares("Dingue de toi", "Dingue de toi", "Dingue de toi"))
        #expect(shares("Arjan Vailly", "Animal", "Animal (Original Motion Picture Soundtrack)"))
    }

    @Test func artistsMatchAcrossSpellings() {
        #expect(SongMatcher.isSameArtist("A. R. Rahman", "AR Rahman"))
        #expect(SongMatcher.isSameArtist("The Weeknd, Ariana Grande", "Ariana Grande"))
        #expect(!SongMatcher.isSameArtist("Ann", "Annie"))
    }

    @Test(arguments: [
        ("夜に駆ける", "夜に駆ける"), ("がらくた", "がらくた"), ("アイドル (Idol)", "アイドル idol"), ("사랑", "사랑"), ("तुम ही हो", "तुम ही हो"),
        ("Café  del Mar!", "cafe del mar"), ("ＡＢＣ", "abc"),
    ])
    func otherScriptsSurviveNormalising(text: String, expected: String) {
        #expect(SongMatcher.normalize(text) == expected)
    }

    @Test func nonLatinSongsMatch() throws {
        let hit = #"{"id":"1","title":"夜に駆ける","artist":"YOASOBI","duration":261}"#
        #expect(try matches(hit, for: "夜に駆ける", by: "YOASOBI", album: "", duration: 262) == ["1"])
    }
}
