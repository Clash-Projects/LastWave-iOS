import Foundation

struct MusicVideoFinder: VideoProviding {
    let catalog: any MusicCatalog
    let resolver: YouTubeStreamResolver

    func video(for track: Track) async throws -> MusicVideo {
        if track.isVideo { return try await resolver.video(id: track.id) }
        // No length: videos often have an intro the song lacks.
        let row = ImportedRow(title: track.title, artist: track.artists.map(\.name).joined(separator: ", "))
        let found = try await catalog.search("\(track.title) \(track.primaryArtist)", scope: .videos).videos
        guard let video = SongFinder.best(found, for: row) else { throw LastWaveError.notFound("There is no video for this song.") }
        return try await resolver.video(id: video.id)
    }
}
