import ImageIO
import UIKit

/// The one cover in the App Group. Song ID and picture share a file, so they are replaced together and
/// nobody shows the cover for another song.
struct SharedArtwork: Codable {
    var trackID: String
    var jpeg: Data

    init(_ image: UIImage, for trackID: String) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let bounds = CGRect(x: 0, y: 0, width: 480, height: 480)
        self.trackID = trackID
        // Wide covers are squeezed into the square, as in `Artwork`.
        jpeg = UIGraphicsImageRenderer(bounds: bounds, format: format)
            .jpegData(withCompressionQuality: 0.85) { _ in image.draw(in: bounds) }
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
