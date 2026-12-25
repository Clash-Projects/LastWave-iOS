import SwiftUI
import UIKit

/// Three colours from a cover, strongest first, and what each appearance makes of them.
struct ArtworkPalette: Hashable, Sendable {
    static let neutral = ArtworkPalette(dominant: [])

    private let colors: [Color.Resolved]

    init(dominant: [Color.Resolved]) {
        let base = dominant.first ?? Color.Resolved(red: 0.3, green: 0.3, blue: 0.32)
        // Always three: a cover with one colour still gets some depth.
        colors = Array(([base] + dominant.dropFirst() + [base.scaled(by: 0.4), base.scaled(by: 0.2)]).prefix(3))
    }

    /// Behind the player, top to bottom. The luminance limits keep `PlayerInk` readable on every cover.
    func background(for scheme: ColorScheme) -> [Color.Resolved] {
        let limits: [ClosedRange<Float>] = scheme == .dark ? [0...0.05, 0...0.035, 0...0.015] : [0.6...1, 0.7...1, 0.8...1]
        return zip(colors, limits).map { $0.limited(to: $1) }
    }

    /// The mini player's quiet surface.
    func surface(for scheme: ColorScheme) -> Color.Resolved {
        background(for: scheme)[0].limited(to: scheme == .dark ? 0...0.03 : 0.8...1)
    }

    /// The most colourful one: a cover is often mostly white or black.
    private var liveliest: Color.Resolved { colors.max { $0.chroma < $1.chroma } ?? colors[0] }

    /// Behind white text, whatever the appearance: a deep colour that gets darker, with a second one between.
    var poster: [Color.Resolved] {
        let main = liveliest
        let other = colors.filter { $0 != main }.max { $0.chroma < $1.chroma } ?? main
        return [main.limited(to: 0.05...0.1), other.limited(to: 0.02...0.05), main.limited(to: 0.006...0.016)]
    }

    /// For charts and other marks on a card; nil for covers without colour.
    func accent(for scheme: ColorScheme) -> Color.Resolved? {
        let main = liveliest
        return main.chroma < 0.12 ? nil : main.limited(to: scheme == .dark ? 0.35...0.7 : 0.03...0.18)
    }

    init?(image: UIImage) {
        let side = 32
        guard let cover = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cover, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }
        self.init(dominant: Self.dominantColors(in: pixels))
    }

    /// Up to three clearly different colours from RGBA pixels. Saturated areas count for more than grey ones of the same size.
    static func dominantColors(in pixels: [UInt8]) -> [Color.Resolved] {
        struct Bucket {
            var sum = SIMD3<Double>()
            var count = 0.0
        }
        var buckets: [Int: Bucket] = [:]
        for offset in stride(from: 0, to: pixels.count - 3, by: 4) {
            let (red, green, blue) = (Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2]))
            let key = (red >> 5) << 6 | (green >> 5) << 3 | blue >> 5
            buckets[key, default: Bucket()].sum += SIMD3(Double(red), Double(green), Double(blue))
            buckets[key, default: Bucket()].count += 1
        }
        let scored = buckets.map { key, bucket -> (key: Int, color: SIMD3<Double>, score: Double) in
            let color = bucket.sum / bucket.count
            let saturation: Double = color.max() - color.min()
            return (key, color, bucket.count * (24 + saturation))
        }
        let ranked = scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }

        var picked: [SIMD3<Double>] = []
        for candidate in ranked where picked.count < 3 {
            let isNew = picked.allSatisfy { other in
                let gap = other - candidate.color
                return (gap * gap).sum() > 60 * 60
            }
            if isNew { picked.append(candidate.color) }
        }
        return picked.map {
            Color.Resolved(red: Float($0.x / 255), green: Float($0.y / 255), blue: Float($0.z / 255))
        }
    }

    // shortcut: never emptied; an entry is a few dozen bytes, so revisit only if covers number in the tens of thousands.
    @MainActor private static var loaded: [URL: ArtworkPalette] = [:]

    @MainActor static func cached(_ url: URL?) -> ArtworkPalette? { url.flatMap { loaded[$0] } }

    @MainActor static func load(_ url: URL) async -> ArtworkPalette? {
        if let palette = loaded[url] { return palette }
        let image: UIImage? = if url.scheme == "demo" {
            ImageRenderer(content: DemoCover(seed: url.lastPathComponent).frame(width: 64, height: 64)).uiImage
        } else {
            // The size Now Playing shows, so its cover is already decoded when the player opens.
            await ArtworkLoader.shared.image(for: url, side: 420)
        }
        guard let image else { return nil }
        let palette = await Task.detached(priority: .userInitiated) { ArtworkPalette(image: image) }.value
        loaded[url] = palette
        return palette
    }
}

extension Color.Resolved {
    var luminance: Float { 0.2126 * linearRed + 0.7152 * linearGreen + 0.0722 * linearBlue }

    /// 0 for greys, 1 for pure colours.
    var chroma: Float { max(red, green, blue) - min(red, green, blue) }

    func scaled(by factor: Float) -> Self {
        Self(colorSpace: .sRGBLinear, red: linearRed * factor, green: linearGreen * factor, blue: linearBlue * factor)
    }

    /// Darkens a colour, or mixes in white, until its luminance is in `range`; the hue stays.
    func limited(to range: ClosedRange<Float>) -> Self {
        if luminance > range.upperBound { return scaled(by: range.upperBound / luminance) }
        guard luminance < range.lowerBound else { return self }
        let white = (range.lowerBound - luminance) / (1 - luminance)
        func mix(_ channel: Float) -> Float { channel + (1 - channel) * white }
        return Self(colorSpace: .sRGBLinear, red: mix(linearRed), green: mix(linearGreen), blue: mix(linearBlue))
    }
}

/// The blurred cover over the palette's colours. Weak enough for `PlayerInk` on any cover.
enum CoverFrost {
    /// Black in dark mode, white in light mode, over the blurred cover.
    static let veil = 0.65
    static let strength = 0.7
}

/// Strengths of the text colour on a cover's background.
enum PlayerInk {
    /// Artist names, times and credits: at least 4.5:1.
    static let secondary = 0.7
    /// Large lyrics that are not being sung: the lowest that keeps 3:1.
    static let otherLyric = 0.5
    static let unsungWord = 0.65
    /// Artist names on the rows of the queue, which are lighter than the page.
    static let queueSecondary = 0.8

    /// White behind the rows of the queue: the player's colours show through, as on the pages of albums.
    static func queueRow(in scheme: ColorScheme) -> Double { scheme == .dark ? 0.07 : 0.55 }
}

extension View {
    /// Keeps `palette` in step with a cover; the old colours stay until the new ones are ready.
    func loadPalette(of url: URL?, into palette: Binding<ArtworkPalette?>) -> some View {
        task(id: url) {
            let loaded = if let url { await ArtworkPalette.load(url) } else { ArtworkPalette?.none }
            if !Task.isCancelled { palette.wrappedValue = loaded ?? .neutral }
        }
    }
}
