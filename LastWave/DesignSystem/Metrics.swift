import SwiftUI

/// Every spacing and radius in the app. Do not write other numbers in views unless the spec names them.
enum Metrics {
    /// Leading and trailing screen inset.
    static let margin: CGFloat = 20
    static let gridGap: CGFloat = 12
    static let sectionGap: CGFloat = 28
    static let rowArtwork: CGFloat = 48
    static let cardArtwork: CGFloat = 160
    static let detailArtwork: CGFloat = 240
    static let minTapTarget: CGFloat = 44
    static let cardRadius: CGFloat = 12
    /// Connected lists: outer corners, inner corners and the gap between rows.
    static let groupRadius: CGFloat = 12
    static let innerRadius: CGFloat = 0
    static let connectedGap: CGFloat = 0

    /// Artwork corners grow with size.
    static func artworkRadius(for side: CGFloat) -> CGFloat {
        // Apple Music artwork corners: tight on rows/cards, a little
        // rounder on the big player cover.
        let base: CGFloat = switch side {
        case ..<60: 6
        case ..<200: 8
        default: 12
        }
        let corner = ArtworkCorner(rawValue: UserDefaults.standard.string(forKey: "artworkCorner") ?? "") ?? .rounded
        return min(base * corner.factor, side / 2)
    }
}
