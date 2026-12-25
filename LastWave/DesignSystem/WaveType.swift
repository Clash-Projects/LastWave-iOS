import CoreText
import SwiftUI
import UIKit

/// LastWave's typeface for titles, numbers and buttons. Running text and list rows keep the system font.
enum WaveTextStyle: CaseIterable {
    /// One huge number or word per screen.
    case hero
    /// The name of a screen, song, album or artist.
    case display
    case title, section, number, button, label

    private struct Spec {
        var size: CGFloat
        var weight: CGFloat
        var width: CGFloat
        var relativeTo: UIFont.TextStyle
        /// Largest size Dynamic Type may reach.
        var limit: CGFloat
    }

    private var spec: Spec {
        switch self {
        case .hero: Spec(size: 54, weight: 800, width: 112, relativeTo: .largeTitle, limit: 72)
        case .display: Spec(size: 32, weight: 760, width: 108, relativeTo: .largeTitle, limit: 46)
        case .title: Spec(size: 24, weight: 720, width: 104, relativeTo: .title2, limit: 38)
        case .section: Spec(size: 20, weight: 700, width: 102, relativeTo: .title3, limit: 34)
        case .number: Spec(size: 26, weight: 740, width: 104, relativeTo: .title2, limit: 40)
        case .button: Spec(size: 17, weight: 660, width: 102, relativeTo: .headline, limit: 26)
        case .label: Spec(size: 14, weight: 620, width: 100, relativeTo: .footnote, limit: 24)
        }
    }

    func uiFont(for size: DynamicTypeSize, isBold: Bool = false) -> UIFont {
        let spec = spec
        func axis(_ tag: String) -> Int { tag.utf8.reduce(0) { $0 << 8 | Int($1) } }
        // The font file only holds what these styles need: weight 600 to 1000, width 100 to 112, optical size 14 to 54, all of it round.
        let variations: [Int: CGFloat] = [
            axis("wght"): min(1000, spec.weight + (isBold ? 120 : 0)),
            axis("wdth"): spec.width,
            axis("opsz"): spec.size,
        ]
        let descriptor = UIFontDescriptor(fontAttributes: [
            .name: "GoogleSansFlex-Regular",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): variations,
        ])
        return UIFontMetrics(forTextStyle: spec.relativeTo).scaledFont(
            for: UIFont(descriptor: descriptor, size: spec.size), maximumPointSize: spec.limit,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        )
    }
}

extension View {
    func waveFont(_ style: WaveTextStyle) -> some View { modifier(WaveFontModifier(style: style)) }
}

private struct WaveFontModifier: ViewModifier {
    let style: WaveTextStyle

    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.legibilityWeight) private var weight

    func body(content: Content) -> some View { content.font(Font(style.uiFont(for: size, isBold: weight == .bold))) }
}
