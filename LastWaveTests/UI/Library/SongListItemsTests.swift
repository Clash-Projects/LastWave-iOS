import Foundation
import Testing
@testable import LastWave

struct SongListItemsTests {
    private func track(_ id: String, _ title: String, artist: String = "A", album: String? = nil) -> Track {
        Track(id: id, title: title, artists: [ArtistRef(name: artist)], album: album.map { AlbumRef(title: $0) })
    }

    @Test func sortingAndFilteringKeepTheStoredPlace() {
        let tracks = [track("1", "Track 10"), track("2", "Élan"), track("3", "Track 9")]
        #expect(songListItems(tracks, sort: .title, filter: "").map(\.index) == [1, 2, 0])
        #expect(songListItems(tracks, sort: .title, filter: " track ").map(\.index) == [2, 0])
        #expect(songListItems(tracks, sort: .original, filter: "elan").map(\.index) == [1])
    }

    @Test func albumsKeepTheirOrderAndMissingOnesComeLast() {
        let tracks = [track("1", "Z"), track("2", "Y", album: "B"), track("3", "X", album: "A"), track("4", "A", album: "B")]
        #expect(songListItems(tracks, sort: .album, filter: "").map(\.track.id) == ["3", "2", "4", "1"])
    }

    @Test func theSameSongTwiceGetsTwoIdentities() {
        let tracks = [track("1", "One"), track("1", "One")]
        #expect(Set(songListItems(tracks, sort: .original, filter: "").map(\.id)).count == 2)
    }

    @Test func filterFindsArtistAndAlbum() {
        let tracks = [track("1", "One", artist: "Mira Vale"), track("2", "Two", album: "Miracle"), track("3", "Three")]
        #expect(songListItems(tracks, sort: .original, filter: "mira").map(\.track.id) == ["1", "2"])
    }

    @Test func historyIsGroupedByDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let midnight = Date(timeIntervalSince1970: 1_766_534_400)
        let entries = [3_600.0, 60, -60, -90_000].map {
            HistoryEntry(id: UUID(), track: track("1", "One"), playedAt: midnight.addingTimeInterval($0))
        }
        #expect(historyDays(entries, calendar: calendar).map(\.entries.count) == [2, 1, 1])
        #expect(historyDays(entries, filter: "nothing", calendar: calendar).isEmpty)
    }

    @Test func downloadsAreGroupedByState() {
        let states: [DownloadItem.State] = [.done(bytes: 1), .failed("No"), .queued, .downloading(0.5)]
        let groups = DownloadGroups(states.enumerated().map { DownloadItem(track: track("\($0)", "S"), state: $1) })
        #expect(groups.finished.map(\.id) == ["0"])
        #expect(groups.failed.map(\.id) == ["1"])
        #expect(groups.active.map(\.id) == ["2", "3"])
    }
}
