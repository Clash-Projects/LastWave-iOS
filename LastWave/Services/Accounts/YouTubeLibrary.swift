import Foundation

/// Reads and changes the library of a signed-in YouTube Music account.
struct YouTubeLibrary: Sendable {
    /// The account's liked songs, as a playlist.
    static let likedID = "LM"

    let session: YouTubeSession
    var tube: InnerTube = .shared

    var catalog: YouTubeCatalog { YouTubeCatalog(tube: tube, session: session) }

    // MARK: Account

    func account() async throws -> MusicAccount {
        guard let header = try await post("account/account_menu", [:]).all("activeAccountHeaderRenderer").first,
              let name = MusicParser.text(header["accountName"]) else { throw LastWaveError.http(status: 401) }
        return MusicAccount(service: .youTube, name: name, artworkURL: MusicParser.artworkURL(header["accountPhoto"], side: 176))
    }

    func channels() async throws -> [YouTubeChannel] {
        let page = try await tube.page("getAccountSwitcherEndpoint", session: session)
        // The answer starts with characters that keep other sites from running it.
        guard let start = page.firstIndex(of: UInt8(ascii: "{")) else { throw LastWaveError.http(status: 401) }
        return Self.channels(in: JSONNode(Data(page[start...])), session: session)
    }

    static func channels(in root: JSONNode, session: YouTubeSession) -> [YouTubeChannel] {
        let channels = root.all("accountItem").compactMap { item -> YouTubeChannel? in
            guard let name = MusicParser.text(item["accountName"]) else { return nil }
            let link = item.all("signinUrl").lazy.compactMap(\.string).first.flatMap { URLComponents(string: $0) }
            func value(_ name: String) -> String? { link?.queryItems?.first { $0.name == name }?.value }
            let pageID = item.all("pageId").lazy.compactMap(\.string).first ?? value("pageid")
            let userIndex = value("authuser").flatMap { Int($0) } ?? 0
            return YouTubeChannel(
                name: name,
                handle: MusicParser.text(item["channelHandle"]),
                artworkURL: MusicParser.artworkURL(item["accountPhoto"], side: 176),
                pageID: pageID,
                userIndex: userIndex,
                isActive: pageID == session.pageID && userIndex == session.userIndex
            )
        }
        return MusicParser.unique(channels)
    }

    // MARK: Changes

    func setLiked(_ id: Track.ID, _ liked: Bool) async throws {
        _ = try await post(liked ? "like/like" : "like/removelike", ["target": ["videoId": id]])
    }

    /// Private, so that nothing becomes public without the user's doing.
    func createPlaylist(named name: String) async throws -> String {
        let answer = try await post("playlist/create", ["title": Self.title(name), "privacyStatus": "PRIVATE"], attempts: 1)
        guard let id = answer["playlistId"].string else { throw LastWaveError.badResponse("YouTube Music didn't create the playlist.") }
        return id
    }

    func rename(_ id: String, to name: String) async throws {
        try await edit(id, [["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": Self.title(name)]])
    }

    func add(_ ids: [Track.ID], to playlist: String) async throws {
        try await edit(playlist, ids.map {
            ["action": "ACTION_ADD_VIDEO", "addedVideoId": $0, "dedupeOption": "DEDUPE_OPTION_SKIP"]
        })
    }

    func remove(_ entries: [EditablePlaylist.Entry], from playlist: String) async throws {
        try await edit(playlist, entries.compactMap { entry in
            entry.entryID.map { ["action": "ACTION_REMOVE_VIDEO", "setVideoId": $0, "removedVideoId": entry.track.id] }
        })
    }

    private func edit(_ playlist: String, _ actions: [[String: String]]) async throws {
        for start in stride(from: 0, to: actions.count, by: 50) {
            let part = Array(actions[start..<min(start + 50, actions.count)])
            let answer = try await post("browse/edit_playlist", ["playlistId": playlist, "actions": part], attempts: 1)
            if let status = answer["status"].string, !status.contains("SUCCEEDED") {
                throw LastWaveError.badResponse("YouTube Music didn't accept the change.")
            }
        }
    }

    /// Angle brackets are not allowed in names.
    private static func title(_ name: String) -> String {
        String(name.replacing("<", with: "(").replacing(">", with: ")").prefix(150))
    }

    private func post(_ endpoint: String, _ fields: InnerTube.Fields, attempts: Int = 2) async throws -> JSONNode {
        JSONNode(try await tube.post(endpoint, fields, session: session, attempts: attempts))
    }
}
