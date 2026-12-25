import SwiftUI

/// The four lines of the app icon, without its background.
struct WaveMark: Shape {
    /// Width over height.
    static let ratio: CGFloat = 707 / 775

    func path(in rect: CGRect) -> Path {
        // Places in the icon, which is 1024 points wide.
        let lines = [
            CGRect(x: 160, y: 321, width: 136, height: 383), CGRect(x: 348, y: 118, width: 140, height: 775),
            CGRect(x: 541, y: 196, width: 136, height: 629), CGRect(x: 730, y: 321, width: 137, height: 383),
        ]
        let scale = min(rect.width / 707, rect.height / 775)
        let fit = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale).translatedBy(x: -513.5, y: -505.5)
        return Path { path in
            for line in lines { path.addRoundedRect(in: line, cornerSize: CGSize(width: line.width / 2, height: line.width / 2), transform: fit) }
        }
    }
}
