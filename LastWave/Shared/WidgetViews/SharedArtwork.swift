import ImageIO
import UIKit
import UniformTypeIdentifiers

/// The one cover file in the App Group. It carries its song's ID, so nobody shows it for another song.
enum SharedArtwork {
    static func jpeg(_ image: UIImage, for trackID: String) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let bounds = CGRect(x: 0, y: 0, width: 480, height: 480)
        // Wide covers are squeezed into the square, as in `Artwork`.
        let square = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in image.draw(in: bounds) }

        let data = NSMutableData()
        guard let pixels = square.cgImage,
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.85,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: trackID],
        ]
        CGImageDestinationAddImage(destination, pixels, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Nil when the file belongs to another song. Decodes no more than `side` points need: extensions get little memory,
    /// and the system rejects Live Activity images larger than their place.
    static func image(for trackID: String?, side: CGFloat, file: URL? = SharedContainer.artworkURL) -> UIImage? {
        guard let trackID, let file, let data = try? Data(contentsOf: file),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
              tiff[kCGImagePropertyTIFFImageDescription] as? String == trackID else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(side * 3),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            .map { UIImage(cgImage: $0, scale: 3, orientation: .up) }
    }
}
