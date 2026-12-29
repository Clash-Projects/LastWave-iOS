import AVFoundation
import Foundation

/// Spotify's Canvas when an account is connected, else Apple Music's moving cover.
/// A downloaded song's loop is saved on disk and wins over the network,
/// so it keeps moving offline.
actor CanvasRepository: CanvasProviding {
    private struct Answer {
        var canvas: CanvasLoop?
        /// A miss can also mean that a service was down, and Apple's cover that Spotify was, so those don't count for long.
        var isFinal: Bool
        var hadSpotify: Bool
        var date = Date.now
    }

    /// A loop saved beside its song's download.
    private struct Stored: Codable {
        var fileName: String
        var isTall: Bool
    }

    private let spotify: @Sendable () async -> SpotifyClient?
    private let apple: AppleMotionArtwork
    private let folder: URL
    private var answers: [Track.ID: Answer] = [:]
    private var stored: [Track.ID: Stored] = [:]

    init(
        spotify: @escaping @Sendable () async -> SpotifyClient?,
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 15, totalTimeout: 40),
        region: String? = Locale.current.region?.identifier,
        folder: URL = .applicationSupportDirectory.appending(path: "Downloads/Canvas")
    ) {
        self.spotify = spotify
        apple = AppleMotionArtwork(fetch: fetch, region: region)
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Loops can be downloaded again, like the songs they belong to.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try? folder.setResourceValues(values)
        if let data = try? Data(contentsOf: folder.appending(path: "index.json")),
           let saved = try? JSONDecoder().decode([Track.ID: Stored].self, from: data) {
            stored = saved.filter { FileManager.default.fileExists(atPath: folder.appending(path: $0.value.fileName).path) }
        }
    }

    func canvas(for track: Track) async -> CanvasLoop? {
        guard track.podcast == nil else { return nil }
        if let local = localLoop(for: track.id) { return local }
        let client = await spotify()
        if let answer = answers[track.id], answer.hadSpotify == (client != nil), answer.isFinal || answer.date.timeIntervalSinceNow > -600 {
            return answer.canvas
        }
        var canvas: CanvasLoop?
        if let client { canvas = try? await client.canvas(for: SongIdentity(track)) }
        if canvas == nil, !Task.isCancelled { canvas = try? await apple.canvas(for: track) }
        if Task.isCancelled { return canvas }
        if answers.count > 200 { answers = [:] }
        answers[track.id] = Answer(canvas: canvas, isFinal: canvas?.isTall ?? false || client == nil && canvas != nil, hadSpotify: client != nil)
        return canvas
    }

    /// Fetches and saves the loop. Runs beside the song download, never
    /// blocking it; any failure simply leaves the song without a loop.
    func downloadCanvas(for track: Track, allowsCellular: Bool) async {
        guard track.podcast == nil, localLoop(for: track.id) == nil,
              let remote = await canvas(for: track), !remote.url.isFileURL
        else { return }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsCellularAccess = allowsCellular
        configuration.allowsConstrainedNetworkAccess = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration)
        // Spotify loops are plain mp4; Apple's are HLS playlists whose
        // segments have to be assembled into one file.
        let temporary: URL?
        if remote.url.pathExtension.lowercased() == "m3u8" {
            temporary = await Self.assembleHLS(remote.url, session: session)
        } else if let (file, response) = try? await session.download(from: remote.url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true {
            temporary = file
        } else {
            temporary = nil
        }
        guard let temporary,
              let bytes = try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 10_000, bytes < 50_000_000
        else { return }
        // The download may have been removed while the loop fetched.
        guard !Task.isCancelled else { return }
        let kind = ["mp4", "mov", "m4v"].contains(remote.url.pathExtension.lowercased())
            ? remote.url.pathExtension.lowercased() : "mp4"
        let name = "\(UUID().uuidString).\(kind)"
        let destination = folder.appending(path: name)
        guard (try? FileManager.default.moveItem(at: temporary, to: destination)) != nil else { return }
        // Never let a broken file win over the network loop: prove it
        // plays before it is stored.
        let asset = AVURLAsset(url: destination)
        guard (try? await asset.load(.isPlayable)) == true,
              ((try? await asset.load(.duration).seconds) ?? 0) > 0, !Task.isCancelled
        else {
            try? FileManager.default.removeItem(at: destination)
            return
        }
        if let old = stored[track.id] { try? FileManager.default.removeItem(at: folder.appending(path: old.fileName)) }
        stored[track.id] = Stored(fileName: name, isTall: remote.isTall)
        answers[track.id] = Answer(canvas: CanvasLoop(url: destination, isTall: remote.isTall), isFinal: true, hadSpotify: true)
        saveIndex()
    }

    func removeCanvas(for trackID: Track.ID) {
        answers[trackID] = nil
        guard let saved = stored.removeValue(forKey: trackID) else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: saved.fileName))
        saveIndex()
    }

    private func localLoop(for trackID: Track.ID) -> CanvasLoop? {
        guard let saved = stored[trackID] else { return nil }
        let url = folder.appending(path: saved.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            stored[trackID] = nil
            saveIndex()
            return nil
        }
        return CanvasLoop(url: url, isTall: saved.isTall)
    }

    private func saveIndex() {
        try? JSONEncoder().encode(stored).write(to: folder.appending(path: "index.json"), options: .atomic)
    }

    /// Downloads an HLS loop's init segment and media segments and joins
    /// them into one fragmented-mp4 file. Nil on anything unexpected;
    /// the caller proves the result plays before storing it.
    private static func assembleHLS(_ playlist: URL, session: URLSession) async -> URL? {
        func text(of url: URL) async -> String? {
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
            else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        func resolve(_ line: String, against base: URL) -> URL? {
            URL(string: line.trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL
        }
        guard var body = await text(of: playlist) else { return nil }
        var base = playlist
        // Master playlist: take the highest-bandwidth variant.
        if body.contains("#EXT-X-STREAM-INF") {
            var best: (bandwidth: Int, url: URL)?
            var pending: Int?
            for line in body.split(separator: "\n").map(String.init) {
                if line.hasPrefix("#EXT-X-STREAM-INF") {
                    pending = line.split(separator: ",").compactMap { part -> Int? in
                        let pair = part.split(separator: "=", maxSplits: 1)
                        return pair.count == 2 && pair[0].contains("BANDWIDTH") ? Int(pair[1]) : nil
                    }.first ?? 0
                } else if !line.hasPrefix("#"), let bandwidth = pending, let url = resolve(line, against: base) {
                    if best == nil || bandwidth > best!.bandwidth { best = (bandwidth, url) }
                    pending = nil
                }
            }
            guard let variant = best?.url, let media = await text(of: variant) else { return nil }
            body = media
            base = variant
        }
        var parts: [URL] = []
        for line in body.split(separator: "\n").map(String.init) {
            if line.hasPrefix("#EXT-X-MAP"), let start = line.range(of: "URI=\""),
               let end = line[start.upperBound...].firstIndex(of: "\""),
               let url = resolve(String(line[start.upperBound..<end]), against: base) {
                parts.append(url)
            } else if !line.hasPrefix("#"), !line.isEmpty, let url = resolve(line, against: base) {
                parts.append(url)
            }
        }
        guard !parts.isEmpty, parts.count <= 200 else { return nil }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: file)
        else { return nil }
        defer { try? handle.close() }
        var total = 0
        for part in parts {
            guard !Task.isCancelled,
                  let (data, response) = try? await session.data(from: part),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
            else {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            total += data.count
            guard total < 50_000_000 else {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            try? handle.write(contentsOf: data)
        }
        return file
    }
}
