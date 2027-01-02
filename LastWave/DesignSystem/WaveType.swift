import CoreText
import SwiftUI
import UIKit

/// Apple Music type scale on the system font (SF): large bold titles,
/// semibold section headers, tight tracking. Accent/branding stay LastWave's.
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
        case .hero: Spec(size: 44, weight: 800, width: 100, relativeTo: .largeTitle, limit: 60)
        case .display: Spec(size: 34, weight: 700, width: 100, relativeTo: .largeTitle, limit: 44)
        case .title: Spec(size: 22, weight: 700, width: 100, relativeTo: .title2, limit: 32)
        case .section: Spec(size: 20, weight: 700, width: 100, relativeTo: .title3, limit: 30)
        case .number: Spec(size: 28, weight: 700, width: 100, relativeTo: .title2, limit: 38)
        case .button: Spec(size: 16, weight: 600, width: 100, relativeTo: .headline, limit: 24)
        case .label: Spec(size: 13, weight: 600, width: 100, relativeTo: .footnote, limit: 20)
        }
    }

    /// SF tracking: large text is set tight, as in Apple Music.
    var tracking: CGFloat {
        switch self {
        case .hero, .display: -0.8
        case .title, .section, .number: -0.4
        case .button, .label: -0.2
        }
    }

    func uiFont(for size: DynamicTypeSize, isBold: Bool = false, choice: WaveFontChoice = .rounded) -> UIFont {
        let spec = spec
        let weight: UIFont.Weight = switch spec.weight + (isBold ? 100 : 0) {
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        default: .heavy
        }
        let base: UIFont
        if let name = choice.fontName, let named = UIFont(name: name, size: spec.size) {
            base = named
        } else if let design = choice.design,
                  let descriptor = UIFont.systemFont(ofSize: spec.size, weight: weight).fontDescriptor.withDesign(design) {
            base = UIFont(descriptor: descriptor, size: spec.size)
        } else {
            base = .systemFont(ofSize: spec.size, weight: weight)
        }
        return UIFontMetrics(forTextStyle: spec.relativeTo).scaledFont(
            for: base, maximumPointSize: spec.limit,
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
    @AppStorage("appFont") private var appFont = WaveFontChoice.rounded.rawValue

    func body(content: Content) -> some View {
        let choice = WaveFontChoice(rawValue: appFont) ?? .rounded
        return content.font(Font(style.uiFont(for: size, isBold: weight == .bold, choice: choice))).tracking(style.tracking)
    }
}

extension WaveFontChoice {
    var design: UIFontDescriptor.SystemDesign? {
        switch self {
        case .rounded: .rounded
        case .system: .default
        case .serif: .serif
        case .mono: .monospaced
        default: nil
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .serif: .serif
        case .mono: .monospaced
        case .system: .default
        default: .rounded
        }
    }

    /// At a point size, bold where the family allows it.
    func font(size: CGFloat, weight: Font.Weight = .bold) -> Font {
        if let fontName { return .custom(fontName, size: size) }
        return .system(size: size, weight: weight, design: fontDesign)
    }
}
