import SwiftUI
import UIKit

/// The accent theme chosen with the app icon. Persisted so it survives relaunch;
/// `.neutral` is the original look and the default.
enum AccentTheme: String, CaseIterable, Identifiable {
    var id: Self { self }
    var title: String { rawValue.capitalized }
    case neutral, green, red, blue, purple, orange, pink, teal

    static let defaultsKey = "accentTheme"

    static var current: AccentTheme {
        AccentTheme(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .neutral
    }

    /// Curated accent per icon colour: deep and muted, never the raw icon
    /// colour. Every pair keeps >= 4.9:1 contrast as text on the background
    /// and as a fill under `onAccent`, in both appearances.
    var accent: (light: UInt32, dark: UInt32) {
        switch self {
        case .neutral: (0x26262B, 0xE9E7E2)   // warm graphite / platinum
        case .green: (0x2E6B4E, 0x8FBFA6)     // deep moss
        case .red: (0xA63A4B, 0xDB97A1)       // muted crimson
        case .blue: (0x3D5C99, 0x9AB4DE)      // slate indigo
        case .purple: (0x6A559C, 0xB8A6DB)    // dusty violet
        case .orange: (0xAC5A2C, 0xE2A87E)    // terracotta
        case .pink: (0xA34E78, 0xDCA3BE)      // dusty rose
        case .teal: (0x2C6E68, 0x86BDB6)      // deep teal
        }
    }

    /// Far end of the accent gradient: a step deeper, same family.
    var gradientEnd: (light: UInt32, dark: UInt32) {
        switch self {
        case .neutral: (0x3A3A40, 0xCFCBC2)
        case .green: (0x24543E, 0x6FA98B)
        case .red: (0x8C2F3E, 0xC47A86)
        case .blue: (0x304A7D, 0x7E9CCB)
        case .purple: (0x55447F, 0x9C88C6)
        case .orange: (0x8F4A23, 0xCC8F5F)
        case .pink: (0x8A3F63, 0xC98CA8)
        case .teal: (0x235954, 0x6AA69E)
        }
    }

    /// Soft tint for glass surfaces: barely-there in light, deep in dark.
    var glassTint: (light: UInt32, dark: UInt32) {
        switch self {
        case .neutral: (0xECEAE6, 0x232326)
        case .green: (0xE3EDE6, 0x16261E)
        case .red: (0xF3E4E6, 0x2A171C)
        case .blue: (0xE4EAF4, 0x161F30)
        case .purple: (0xEAE6F2, 0x201A2E)
        case .orange: (0xF4E8DE, 0x2B1D13)
        case .pink: (0xF4E6EC, 0x2A1821)
        case .teal: (0xE2EEEC, 0x142625)
        }
    }

    /// Text and symbols on the accent.
    var onAccent: (light: UInt32, dark: UInt32) {
        switch self {
        case .neutral: (0xFFFFFF, 0x17171A)
        case .green: (0xFFFFFF, 0x10241A)
        case .red: (0xFFFFFF, 0x2E1218)
        case .blue: (0xFFFFFF, 0x101E36)
        case .purple: (0xFFFFFF, 0x211736)
        case .orange: (0xFFFFFF, 0x2E1A0E)
        case .pink: (0xFFFFFF, 0x2E1421)
        case .teal: (0xFFFFFF, 0x0D2422)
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
        return Color(light: accent.light, dark: accent.dark, saturation: AccentIntensity.current.saturation)
    }
    /// Accent gradient for prominent fills and hero surfaces.
    static var waveAccentGradient: LinearGradient {
        let theme = AccentTheme.current
        return LinearGradient(
            colors: [Color(light: theme.accent.light, dark: theme.accent.dark, saturation: AccentIntensity.current.saturation),
                     Color(light: theme.gradientEnd.light, dark: theme.gradientEnd.dark, saturation: AccentIntensity.current.saturation)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    /// Soft themed tint behind glass cards and banners.
    static var waveGlassTint: Color {
        let tint = AccentTheme.current.glassTint
        return Color(light: tint.light, dark: tint.dark)
    }
    /// Text and symbols on `waveAccent`.
    static var waveOnAccent: Color {
        let onAccent = AccentTheme.current.onAccent
        return Color(light: onAccent.light, dark: onAccent.dark)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }

    init(light: UInt32, dark: UInt32, saturation: Double) {
        self.init(uiColor: UIColor {
            UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light).withSaturation(saturation)
        })
    }
}

extension AccentIntensity {
    static var current: AccentIntensity {
        AccentIntensity(rawValue: UserDefaults.standard.string(forKey: "accentIntensity") ?? "") ?? .balanced
    }
}

private extension UIColor {
    func withSaturation(_ factor: Double) -> UIColor {
        guard factor != 1 else { return self }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        return UIColor(hue: h, saturation: min(1, s * factor), brightness: b, alpha: a)
    }

    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
