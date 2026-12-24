import SwiftUI

/// Every spacing and radius in the app. Do not write other numbers in views unless the spec names them.
enum Metrics {
    /// Leading and trailing screen inset.
    static let margin: CGFloat = 20
    static let gridGap: CGFloat = 16
    static let sectionGap: CGFloat = 32
    static let rowArtwork: CGFloat = 48
    static let cardArtwork: CGFloat = 160
    static let detailArtwork: CGFloat = 240
    static let minTapTarget: CGFloat = 44

    /// Artwork corners grow with size, as in Apple Music.
    static func artworkRadius(for side: CGFloat) -> CGFloat {
        switch side {
        case ..<60: 6
        case ..<200: 10
        default: 14
        }
    }
}
