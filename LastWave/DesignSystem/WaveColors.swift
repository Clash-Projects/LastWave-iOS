import SwiftUI
import UIKit

/// The accent theme chosen with the app icon. Persisted so it survives relaunch;
/// `.neutral` is the original look and the default.
enum AccentTheme: String, CaseIterable {
    case neutral, green, red, blue, purple, orange, pink, teal

    static let defaultsKey = "accentTheme"

    static var current: AccentTheme {
        AccentTheme(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .neutral
    }

    /// Accent in light and dark mode; saturated themes brighten slightly in dark mode.
    var accent: (light: UInt32, dark: UInt32) {
        switch self {
        case .neutral: (0x17171A, 0xF4F4F6)
        case .green: (0x4C7A00, 0xBFF30C)
        case .red: (0xE0243A, 0xFF4D63)
        case .blue: (0x2563EB, 0x5B8CFF)
        case .purple: (0x7C3AED, 0xA678FF)
        case .orange: (0xE85D04, 0xFF8A3D)
        case .pink: (0xDB2777, 0xFF5CA8)
        case .teal: (0x0D9488, 0x2DD4BF)
        }
    }

    /// Text and symbols on the accent.
    var onAccent: (light: UInt32, dark: UInt32) {
        switch self {
        case .neutral: (0xFFFFFF, 0x0C0C0E)
        case .green: (0xFFFFFF, 0x023C42)
        case .red, .blue, .purple, .orange, .pink, .teal: (0xFFFFFF, 0xFFFFFF)
        }
    }
}

/// LastWave's surfaces. Neutral in both appearances unless an accent theme is chosen:
/// then `waveAccent` (and text on it) follows the selected app icon colour.
extension Color {
    static let waveBackground = Color(light: 0xF6F6F8, dark: 0x0C0C0E)
    static let waveCard = Color(light: 0xFFFFFF, dark: 0x161619)
    /// Controls and chips, on the background or on a card.
    static let waveControl = Color(light: 0xE9E9ED, dark: 0x232328)
    /// The themed accent: near black/white by default, the icon colour when themed.
    static var waveAccent: Color {
        let accent = AccentTheme.current.accent
        return Color(light: accent.light, dark: accent.dark)
    }
    /// Text and symbols on `waveAccent`.
    static var waveOnAccent: Color {
        let onAccent = AccentTheme.current.onAccent
        return Color(light: onAccent.light, dark: onAccent.dark)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
