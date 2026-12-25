import Foundation
import Observation

@MainActor
@Observable
final class DemoAccounts: AccountManaging {
    private(set) var accounts = [MusicAccount(service: .youTube, name: "Mira Vale")]

    func connect(_ service: MusicService, cookies: String) async throws { accounts.append(MusicAccount(service: service, name: "Mira Vale")) }
    func disconnect(_ service: MusicService) { accounts.removeAll { $0.service == service } }
    func channels() async throws -> [YouTubeChannel] {
        [
            YouTubeChannel(name: "Mira Vale", handle: "@miravale", userIndex: 0, isActive: true),
            YouTubeChannel(name: "Glass Garden", handle: "@glassgarden", pageID: "1", userIndex: 0, isActive: false),
        ]
    }
    func select(_ channel: YouTubeChannel) {}
    func playlists(of service: MusicService) async throws -> [PlaylistSummary] { DemoContent.playlists }
    func songs(of service: MusicService, playlist: String?) async throws -> ImportedList {
        ImportedList(title: "Night Drive", rows: [], tracks: DemoContent.tracks)
    }
}

@MainActor
@Observable
final class DemoSync: LibrarySyncing {
    private(set) var isOn = true
    let isRunning = false
    let lastSync: Date? = Date(timeIntervalSinceNow: -300)
    let problem: String? = nil
    func setOn(_ on: Bool) { isOn = on }
    func refresh() {}
}

@MainActor
@Observable
final class DemoImporter: PlaylistImporting {
    private(set) var state = ImportState.finished(
        ImportResult(title: "Night Drive", found: 48, missing: ["Paper Lanterns – The Quiet Hours", "Low Tide – Mira Vale"], isCutShort: false)
    )
    func start(_ source: ImportSource) { state = .matching(title: "Night Drive", done: 12, total: 50) }
    func reset() { state = .idle }
}

struct DemoVideos: CanvasProviding, VideoProviding {
    func canvas(for track: Track) async -> CanvasLoop? { nil }
    func video(for track: Track) async throws -> MusicVideo { throw LastWaveError.notFound("There is no video for this song.") }
}

struct DemoHeadphones: HeadphoneProviding {
    func models(matching query: String) async throws -> [HeadphoneModel] { [HeadphoneModel(name: query, source: "Demo", path: query)] }
    func profile(of model: HeadphoneModel) async throws -> HeadphoneProfile { HeadphoneProfile(model: model, preamp: 0, filters: [.flat]) }
}
