import Foundation
import Testing
@testable import LastWave

struct PodcastTests {
    private let lex = PodcastShow(id: "MPSPLEX", title: "Lex")

    @Test func homeHasShowsAndEpisodes() async throws {
        let shelves = try await FakeYouTube.catalog(["FEmusic_podcasts": "podcasts"]).podcastShelves()
        #expect(shelves.map(\.title) == ["Popular shows", "Popular episodes"])
        #expect(shelves[0].shows.map(\.title) == ["ALOFOKE RADIO SHOW PODCAST", "Financial Audit"])
        #expect(shelves[0].shows[1].publisher == "Caleb Hammer")
        let episode = try #require(shelves[1].episodes.first)
        #expect(episode.id == "wL9gdHHpMGU")
        #expect(episode.published == "22h ago")
        #expect(episode.track.duration == 11_760)
        #expect(episode.track.podcast?.title == "Nightcap")
        #expect(episode.track.podcast?.id?.hasPrefix("MPSP") == true)
        #expect(episode.track.artistLine == "Nightcap")
    }

    @Test func showContinuesWithOlderEpisodes() async throws {
        let catalog = FakeYouTube.catalog(["MPSPLEX": "podcast", "token": "podcast-older"])
        let page = try await catalog.podcast(lex)
        #expect(page.show.title == "Lex Fridman Podcast")
        #expect(page.show.publisher == "Lex Fridman")
        #expect(page.about?.hasPrefix("Conversations") == true)
        #expect(page.episodes.episodes.map(\.track.duration) == [9_180, 13_200])
        #expect(page.episodes.episodes.allSatisfy { $0.track.podcast?.id == "MPSPLEX" })
        let older = try await catalog.episodes(of: page.show, continuation: try #require(page.episodes.continuation))
        #expect(older.episodes.map(\.id) == ["_bBRVNkAfkQ", "Qp0rCU49lMs"])
        #expect(older.continuation != nil)
    }

    @Test func searchFindsShowsAndEpisodes() async throws {
        let fake = FakeYouTube(answer: { request in
            let isEpisodes = request.json["params"].string?.hasPrefix("EgWKAQJIA") == true
            return (200, try fixture(isEpisodes ? "podcast-episodes" : "podcast-shows"))
        })
        let found = try await YouTubeCatalog(tube: fake.tube).searchPodcasts("science")
        #expect(found.shows.map(\.title) == ["A Question of Science with Brian Cox", "The Rest Is Science"])
        #expect(found.episodes.map(\.published) == ["May 11, 2025", "Aug 7, 2025"])
        #expect(found.episodes.first?.track.podcast?.title == "Mr. English Podcast")
    }

    @Test(arguments: [(" • 3 hr 16 min", 11_760.0), ("19 min", 1_140), ("45 sec", 45), ("1 hr", 3_600), ("1:02:03", 3_723)])
    func readsDurations(text: String, seconds: Double) { #expect(PodcastParser.duration(text) == seconds) }

    @MainActor @Test func storeRemembersWhereEpisodesStopped() throws {
        let file = temporaryFolder().appending(path: "Podcasts.json")
        var episode = stubTrack("Episode", by: "Show", duration: 3_600)
        let store = PodcastStore(file: file)
        store.record(600, of: 3_600, in: episode)
        // Songs are none of its business.
        #expect(store.progress.isEmpty)
        episode.podcast = PodcastRef(id: lex.id, title: lex.title)
        store.record(4, of: 3_600, in: episode)
        #expect(store.progress.isEmpty)
        store.record(600, of: 3_600, in: episode)
        store.setFollowed(lex, true)

        let reopened = PodcastStore(file: file)
        #expect(reopened.isFollowed(lex))
        #expect(reopened.resumePosition(in: episode) == 600)
        #expect(reopened.unfinished.count == 1)
        reopened.record(3_500, of: 3_600, in: episode)
        #expect(reopened.resumePosition(in: episode) == 0)
        #expect(reopened.unfinished.isEmpty)
    }
}
