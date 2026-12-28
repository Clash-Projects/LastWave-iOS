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
    static let cardRadius: CGFloat = 28
    /// Connected lists: outer corners, inner corners and the gap between rows.
    static let groupRadius: CGFloat = 24
    static let innerRadius: CGFloat = 6
    static let connectedGap: CGFloat = 2

    /// Artwork corners grow with size.
    static func artworkRadius(for side: CGFloat) -> CGFloat {
        let base: CGFloat = switch side {
        case ..<60: 12
        case ..<200: 20
        default: 28
        }
        let corner = ArtworkCorner(rawValue: UserDefaults.standard.string(forKey: "artworkCorner") ?? "") ?? .rounded
        return min(base * corner.factor, side / 2)
    }
}
