import SwiftUI
import UIKit

/// Three colours from a cover, strongest first, dark enough for white text.
struct ArtworkPalette: Hashable, Sendable {
    /// Highest relative luminance of each colour. At 0.08, 70 % white text still has 4.5:1.
    static let ceilings: [Float] = [0.08, 0.055, 0.03]
    static let neutral = ArtworkPalette(dominant: [])

    let colors: [Color.Resolved]

    init(dominant: [Color.Resolved]) {
        let base = dominant.first ?? Color.Resolved(red: 0.3, green: 0.3, blue: 0.32)
        // A cover with one colour still gets some depth.
        let filled = dominant + [base.scaled(by: 0.4), base.scaled(by: 0.2), base.scaled(by: 0.1)]
        colors = zip(filled, Self.ceilings).map { $0.scaled(by: min(1, $1 / max($0.luminance, 0.0001))) }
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

    func scaled(by factor: Float) -> Self {
        Self(colorSpace: .sRGBLinear, red: linearRed * factor, green: linearGreen * factor, blue: linearBlue * factor)
    }
}

/// The cover's colours, drifting slowly while music plays.
struct PlayerBackground: View {
    let artworkURL: URL?

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var palette: ArtworkPalette?
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var start = Date.now
    /// Where the drift stopped, so that it goes on from there.
    @State private var restingPhase: TimeInterval = 0

    var body: some View {
        let moves = services.player.isPlaying && !reduceMotion && !isLowPower
        let shown = palette ?? ArtworkPalette.cached(artworkURL) ?? .neutral
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !moves)) { context in
            ZStack {
                ArtworkMesh(palette: shown, phase: moves ? context.date.timeIntervalSince(start) : restingPhase)
                    .id(shown)
                    .transition(.opacity)
            }
            .animation(.smooth(duration: 1), value: shown)
        }
        .onChange(of: moves) { _, moves in
            if moves {
                start = Date(timeIntervalSinceNow: -restingPhase)
            } else {
                restingPhase = Date.now.timeIntervalSince(start)
            }
        }
        .task(id: artworkURL) {
            guard let artworkURL else { return palette = .neutral }
            let loaded = await ArtworkPalette.load(artworkURL)
            if !Task.isCancelled { palette = loaded ?? .neutral }
        }
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange).map({ _ in () }) {
                isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ArtworkMesh: View {
    let palette: ArtworkPalette
    let phase: TimeInterval

    var body: some View {
        let colors = palette.colors.map { Color($0) }
        MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [drift(0.11), 0], [1, 0],
                [0, drift(0.13)], [drift(0.17), drift(0.14)], [1, drift(0.09)],
                [0, 1], [drift(0.12), 1], [1, 1],
            ],
            colors: [
                colors[0], colors[1], colors[0],
                colors[1], colors[0], colors[2],
                colors[2], colors[1], colors[2],
            ]
        )
    }

    private func drift(_ speed: Double) -> Float { Float(0.5 + 0.22 * sin(phase * speed + speed * 40)) }
}
