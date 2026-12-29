import CryptoKit
import ImageIO
import SwiftUI
import UIKit

/// Square cover art. Wide pictures are squeezed into the square, never cropped, so titles on video thumbnails stay readable.
struct Artwork: View {
    let url: URL?
    /// Fixed side in points; nil fills the width it is offered.
    var side: CGFloat?
    var isCircle = false
    /// False for a cover that runs to the edges of the screen.
    var hasCorners = true
    /// The song it belongs to, if any: then a video's frame gives way to the square cover.
    var track: Track?

    @Environment(AppServices.self) private var services: AppServices?
    @State private var loaded: UIImage?

    private var pixelSide: CGFloat { side ?? 420 }
    private var shownURL: URL? { services?.covers.square(for: url, of: track?.id) ?? url }
    /// The previous cover stays up until the next one is ready.
    private var image: UIImage? { shownURL.flatMap { ArtworkLoader.shared.cached($0, side: pixelSide) } ?? loaded }

    var body: some View {
        content
            .aspectRatio(1, contentMode: .fit)
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { if hasCorners { shape.stroke(.primary.opacity(0.08), lineWidth: 0.5) } }
            .accessibilityHidden(true)
            .task(id: track?.id) { if let track, !track.isLocal { await services?.covers.lookUp(track) } }
            .task(id: shownURL) {
                guard let url = shownURL, url.scheme != "demo" else { return loaded = nil }
                let image = await ArtworkLoader.shared.image(for: url, side: pixelSide)
                if !Task.isCancelled { loaded = image }
            }
    }

    private var shape: AnyShape {
        if !hasCorners { return AnyShape(Rectangle()) }
        return isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: Metrics.artworkRadius(for: side ?? 320), style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        if let url, url.scheme == "demo" {
            DemoCover(seed: url.lastPathComponent)
        } else if let image {
            Image(uiImage: image).resizable()
        } else {
            Rectangle().fill(.quaternary).overlay {
                Image(systemName: isCircle ? "person.fill" : "music.note")
                    .font(.system(size: (side ?? 240) * 0.3))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

extension Artwork {
    init(track: Track?, side: CGFloat? = nil) { self.init(url: track?.artworkURL, side: side, track: track) }
}

/// Decodes covers off the main thread at the size they are shown.
/// A downloaded song's cover is also kept on disk (see `downloadArtwork`),
/// and that copy is read before the network, so it shows offline.
@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()

    typealias Fetch = @Sendable (URL, Bool) async -> Data?

    private let cache = NSCache<NSString, UIImage>()
    private var running: [String: Task<UIImage?, Never>] = [:]
    private var downloading: [String: Task<Bool, Never>] = [:]
    /// Memory-cache keys per cover, so removing a download can evict its picture.
    private var keysByURL: [String: Set<String>] = [:]
    private nonisolated let folder: URL
    private nonisolated let fetch: Fetch

    init(
        folder: URL = .applicationSupportDirectory.appending(path: "Downloads/Artwork"),
        fetch: @escaping Fetch = ArtworkLoader.liveFetch
    ) {
        self.folder = folder
        self.fetch = fetch
        cache.totalCostLimit = 80 * 1024 * 1024
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Covers can be downloaded again, like the songs they belong to.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try? folder.setResourceValues(values)
    }

    nonisolated static func liveFetch(_ url: URL, allowsCellular: Bool) async -> Data? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsCellularAccess = allowsCellular
        configuration.allowsConstrainedNetworkAccess = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        guard let (data, response) = try? await URLSession(configuration: configuration).data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
        else { return nil }
        return data
    }

    private func key(_ url: URL, _ side: CGFloat) -> String { "\(Int(side * 3))|\(url.absoluteString)" }

    private nonisolated func fileURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return folder.appending(path: digest.map { String(format: "%02x", $0) }.joined())
    }

    func cached(_ url: URL, side: CGFloat) -> UIImage? { cache.object(forKey: key(url, side) as NSString) }

    /// Whether this cover is saved on disk for offline use.
    func hasOfflineArtwork(for url: URL) -> Bool {
        let size = (try? fileURL(for: url).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > 0
    }

    /// Saves a cover beside its song's download. Best effort: failure
    /// simply leaves the song to fetch its picture when online.
    @discardableResult
    func downloadArtwork(for url: URL, allowsCellular: Bool) async -> Bool {
        guard url.scheme == "http" || url.scheme == "https" else { return false }
        if let task = downloading[url.absoluteString] { return await task.value }
        let file = fileURL(for: url)
        let fetch = self.fetch
        let task = Task<Bool, Never>.detached(priority: .utility) {
            // Already saved and still a picture: nothing to do.
            if let saved = try? Data(contentsOf: file), Self.thumbnail(saved, pixels: 96) != nil { return true }
            guard let data = await fetch(url, allowsCellular),
                  !data.isEmpty, data.count < 15_000_000,
                  Self.thumbnail(data, pixels: 420) != nil
            else { return false }
            return (try? data.write(to: file, options: .atomic)) != nil
        }
        downloading[url.absoluteString] = task
        let saved = await task.value
        downloading[url.absoluteString] = nil
        if saved { _ = await image(for: url, side: 420) }
        return saved
    }

    /// Deletes the saved copy (the download it belonged to is gone).
    func removeArtwork(for url: URL) {
        try? FileManager.default.removeItem(at: fileURL(for: url))
        for key in keysByURL.removeValue(forKey: url.absoluteString) ?? [] {
            cache.removeObject(forKey: key as NSString)
        }
    }

    /// Bytes of saved cover images on disk.
    var imageCacheBytes: Int64 {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.reduce(0) { total, name in
            total + Int64((try? folder.appending(path: name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Clears memory and disk cover images. Downloaded songs keep
    /// playing; their covers simply fetch again when online.
    func clearImageCache() {
        cache.removeAllObjects()
        keysByURL = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    func image(for url: URL, side: CGFloat) async -> UIImage? {
        if let cached = cached(url, side: side) { return cached }
        let pixels = Int(side * 3)
        let key = key(url, side)
        if let task = running[key] { return await task.value }

        let file = fileURL(for: url)
        let task = Task<UIImage?, Never>.detached(priority: .userInitiated) {
            // The downloaded copy first: no network needed offline.
            if let saved = try? Data(contentsOf: file), let image = Self.thumbnail(saved, pixels: pixels) {
                return image
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return Self.thumbnail(data, pixels: pixels)
        }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image {
            cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4))
            keysByURL[url.absoluteString, default: []].insert(key)
        }
        return image
    }

    private nonisolated static func thumbnail(_ data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// Drawn cover for demo content, stable for each seed.
struct DemoCover: View {
    let seed: String

    var body: some View {
        let number = seed.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value }
        let hue = Double(number % 360) / 360
        let second = (hue + 0.12 + Double(number / 360 % 20) / 100).truncatingRemainder(dividingBy: 1)
        GeometryReader { proxy in
            let side = proxy.size.width
            ZStack {
                LinearGradient(
                    colors: [Color(hue: hue, saturation: 0.72, brightness: 0.86), Color(hue: second, saturation: 0.8, brightness: 0.36)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Circle()
                    .fill(.white.opacity(0.2))
                    .frame(width: side * 0.72)
                    .offset(x: side * (Double(number % 5) - 2) * 0.13, y: side * 0.24)
                Circle()
                    .strokeBorder(.white.opacity(0.34), lineWidth: side * 0.02)
                    .frame(width: side * 0.44)
                    .offset(x: -side * 0.14, y: -side * (0.08 + Double(number % 3) * 0.06))
            }
        }
        .clipped()
    }
}
