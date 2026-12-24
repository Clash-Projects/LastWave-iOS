import ImageIO
import SwiftUI
import UIKit

/// Square cover art. Wide pictures are squeezed into the square, never cropped, so titles on video thumbnails stay readable.
struct Artwork: View {
    let url: URL?
    /// Fixed side in points; nil fills the width it is offered.
    var side: CGFloat?
    var isCircle = false

    @State private var image: UIImage?

    var body: some View {
        content
            .aspectRatio(1, contentMode: .fit)
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { shape.stroke(.primary.opacity(0.08), lineWidth: 0.5) }
            .accessibilityHidden(true)
            .task(id: url) {
                image = nil
                guard let url, url.scheme != "demo" else { return }
                image = await ArtworkLoader.shared.image(for: url, side: side ?? 420)
            }
    }

    private var shape: AnyShape {
        isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: Metrics.artworkRadius(for: side ?? 320), style: .continuous))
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

/// Decodes covers off the main thread at the size they are shown.
actor ArtworkLoader {
    static let shared = ArtworkLoader()

    private let cache = NSCache<NSString, UIImage>()
    private var running: [String: Task<UIImage?, Never>] = [:]

    init() { cache.totalCostLimit = 80 * 1024 * 1024 }

    func image(for url: URL, side: CGFloat) async -> UIImage? {
        let pixels = Int(side * 3)
        let key = "\(pixels)|\(url.absoluteString)"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if let task = running[key] { return await task.value }

        let task = Task<UIImage?, Never>.detached(priority: .userInitiated) {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image {
            cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4))
        }
        return image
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
