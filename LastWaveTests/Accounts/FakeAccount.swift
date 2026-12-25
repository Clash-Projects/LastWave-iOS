import Foundation
@testable import LastWave

/// A YouTube Music account that remembers its likes and playlists.
final class FakeAccount: Sendable {
    struct Playlist {
        var title: String
        var songs: [String]
        var isOwn = true
    }

    struct State {
        var liked: [String] = []
        var playlists: [String: Playlist] = [:]
        var writes = 0
        var isSignedOut = false
        /// Liked songs that no longer play and come without an ID.
        var brokenLikes = 0
        /// Songs YouTube doesn't take.
        var refused: Set<String> = []
        var history: [(title: String, songs: [String])] = []
        /// Addresses opened to report a play, and how YouTube answers the next ones.
        var plays: [URL] = []
        var playAnswers: [Int] = []
    }

    let state: Mutex<State>

    init(_ state: State = State()) { self.state = Mutex(state) }

    var tube: InnerTube { FakeYouTube(answer: { try self.answer($0) }, file: { self.play($0) }).tube }

    private func play(_ request: URLRequest) -> FakeYouTube.Answer {
        state.withLock { state in
            if let url = request.url { state.plays.append(url) }
            return (state.playAnswers.isEmpty ? 204 : state.playAnswers.removeFirst(), Data())
        }
    }

    private func answer(_ request: URLRequest) throws -> FakeYouTube.Answer {
        let body = request.json
        return try state.withLock { state in
            if state.isSignedOut { return (401, Data()) }
            func done(_ json: String = "{}") -> FakeYouTube.Answer { (200, Data(json.utf8)) }
            switch request.url?.path.split(separator: "/v1/").last.map(String.init) ?? "" {
            case "account/account_menu":
                return done(#"{"x":{"activeAccountHeaderRenderer":{"accountName":{"runs":[{"text":"Tester"}]}}}}"#)
            case "browse":
                let id = body["browseId"].string ?? ""
                if id == "FEmusic_liked_playlists" { return done(Self.grid(state.playlists)) }
                if id == "FEmusic_history" { return done(Self.history(state.history)) }
                if id == "VLLM", request.value(forHTTPHeaderField: "Authorization") == nil { return (404, Data()) }
                if id == "VLLM" { return done(Self.page("Liked Music", state.liked, isOwn: false, broken: state.brokenLikes)) }
                guard let list = state.playlists[String(id.dropFirst(2))] else { return (404, Data()) }
                return done(Self.page(list.title, list.songs, isOwn: list.isOwn))
            case "player":
                let id = body["videoId"].string ?? ""
                return done(#"{"playbackTracking":{"videostatsPlaybackUrl":{"baseUrl":"https://s.youtube.com/api/stats/playback?docid=\#(id)&ver=1"}}}"#)
            case "like/like", "like/removelike":
                let id = body["target", "videoId"].string ?? ""
                if state.refused.contains(id) { return (400, Data()) }
                state.writes += 1
                state.liked.removeAll { $0 == id }
                if request.url?.lastPathComponent == "like" { state.liked.insert(id, at: 0) }
                return done()
            case "playlist/create":
                state.writes += 1
                let id = "PLmade\(state.playlists.count)"
                state.playlists[id] = Playlist(title: body["title"].string ?? "", songs: [])
                return done(#"{"playlistId":"\#(id)"}"#)
            case "browse/edit_playlist":
                state.writes += 1
                let id = body["playlistId"].string ?? ""
                let actions = body["actions"].array
                if actions.contains(where: { state.refused.contains($0["addedVideoId"].string ?? "") }) { return (400, Data()) }
                for action in actions {
                    if let song = action["addedVideoId"].string { state.playlists[id]?.songs.append(song) }
                    if let entry = action["setVideoId"].string { state.playlists[id]?.songs.removeAll { "entry-\($0)" == entry } }
                    if let name = action["playlistName"].string { state.playlists[id]?.title = name }
                }
                return done(#"{"status":"STATUS_SUCCEEDED"}"#)
            default: return (404, Data())
            }
        }
    }

    private static func grid(_ playlists: [String: Playlist]) -> String {
        let cards = playlists.sorted { $0.key < $1.key }.map { id, list in
            #"""
            {"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"\#(list.title)"}]},"navigationEndpoint":{"browseEndpoint":{"browseId":"VL\#(id)",
            "browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_PLAYLIST"}}}}}}
            """#
        }
        return #"{"contents":{"gridRenderer":{"items":[\#(cards.joined(separator: ","))]}}}"#
    }

    private static func history(_ groups: [(title: String, songs: [String])]) -> String {
        let shelves = groups.map { group in
            #"{"musicShelfRenderer":{"title":{"runs":[{"text":"\#(group.title)"}]},"contents":[\#(rows(group.songs).joined(separator: ","))]}}"#
        }
        return #"""
            {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{
            "contents":[\#(shelves.joined(separator: ","))]}}}}]}}}
            """#
    }

    private static func rows(_ songs: [String]) -> [String] {
        songs.map { id in
            #"""
            {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"\#(id)","playlistSetVideoId":"entry-\#(id)"},"flexColumns":[
            {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Song \#(id)"}]}}},
            {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Artist"}]}}}]}}
            """#
        }
    }

    private static func page(_ title: String, _ songs: [String], isOwn: Bool, broken: Int = 0) -> String {
        let rows = Self.rows(songs) + Array(repeating: #"{"musicResponsiveListItemRenderer":{"flexColumns":[]}}"#, count: broken)
        let header = #"{"musicResponsiveHeaderRenderer":{"title":{"runs":[{"text":"\#(title)"}]}}}"#
        let top = isOwn ? #"{"musicEditablePlaylistDetailHeaderRenderer":{"header":\#(header)}}"# : header
        return #"""
            {"contents":{"twoColumnBrowseResultsRenderer":{"tabs":[\#(top)],
            "secondaryContents":{"sectionListRenderer":{"contents":[{"musicPlaylistShelfRenderer":{"contents":[\#(rows.joined(separator: ","))]}}]}}}}}
            """#
    }
}
