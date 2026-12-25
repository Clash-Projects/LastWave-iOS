import ImageIO
import UIKit

/// The one cover in the App Group. Song ID and picture share a file, so they are replaced together and
/// nobody shows the cover for another song.
struct SharedArtwork: Codable {
    var trackID: String
    var jpeg: Data

    init(_ image: UIImage, for trackID: String) {
        self.trackID = trackID
        jpeg = Self.jpeg(image, side: 480, quality: 0.85)
    }

    /// Small enough for the state of a Live Activity.
    static func tiny(_ image: UIImage) -> Data? {
        stride(from: CGFloat(96), through: 32, by: -8).lazy.map { Self.jpeg(image, side: $0, quality: 0.5) }.first { $0.count <= 1_500 }
    }

    private static func jpeg(_ image: UIImage, side: CGFloat, quality: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        // Wide covers are squeezed into the square, as in `Artwork`.
        return UIGraphicsImageRenderer(bounds: bounds, format: format).jpegData(withCompressionQuality: quality) { _ in image.draw(in: bounds) }
    }

    func write(to file: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    /// Nil when the file belongs to another song. Decodes no more than `side` points need: extensions get little memory,
    /// and the system rejects Live Activity images larger than their place.
    static func image(for trackID: String?, side: CGFloat, file: URL? = SharedContainer.artworkURL) -> UIImage? {
        guard let file, let data = try? Data(contentsOf: file),
              let shared = try? PropertyListDecoder().decode(SharedArtwork.self, from: data), shared.trackID == trackID,
              let source = CGImageSourceCreateWithData(shared.jpeg as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(side * 3),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            .map { UIImage(cgImage: $0, scale: 3, orientation: .up) }
    }
}
