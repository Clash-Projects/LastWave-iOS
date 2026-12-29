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


/// A full colour theme for the whole app: accent, gradient, glass tint and
/// the page/card/control surfaces all move together. Chosen in
/// Settings > Appearance with preview swatches; persisted across relaunch.
/// Until one is picked explicitly, the theme follows the app-icon accent,
/// so existing installs keep the look they already chose.
enum WaveTheme: String, CaseIterable, Identifiable {
    var id: Self { self }
    case graphite, midnight, ocean, sunset, forest, rose, violet, crimson, teal, amber

    static let defaultsKey = "colorTheme"

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .graphite: "circle.lefthalf.filled"
        case .midnight: "moon.stars.fill"
        case .ocean: "water.waves"
        case .sunset: "sun.horizon.fill"
        case .forest: "leaf.fill"
        case .rose: "camera.macro"
        case .violet: "sparkles"
        case .crimson: "flame.fill"
        case .teal: "drop.fill"
        case .amber: "sun.max.fill"
        }
    }

    /// The explicit pick, or the theme matching the current icon accent.
    static var current: WaveTheme {
        if let picked = WaveTheme(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") {
            return picked
        }
        return switch AccentTheme.current {
        case .neutral: .graphite
        case .green: .forest
        case .red: .crimson
        case .blue: .ocean
        case .purple: .violet
        case .orange: .sunset
        case .pink: .rose
        case .teal: .teal
        }
    }

    struct Palette {
        var accent, gradientEnd, glassTint, background, card, control, onAccent: (light: UInt32, dark: UInt32)
    }

    /// Curated and muted, never raw saturated colour: accents keep text
    /// contrast in both appearances, surfaces are only a breath of tint.
    var palette: Palette {
        switch self {
        case .graphite: Palette(
            accent: (0x26262B, 0xE9E7E2), gradientEnd: (0x3A3A40, 0xCFCBC2),
            glassTint: (0xECEAE6, 0x232326), background: (0xFFFFFF, 0x000000),
            card: (0xF2F2F7, 0x1C1C1E), control: (0xE9E9EB, 0x2C2C2E),
            onAccent: (0xFFFFFF, 0x17171A))
        case .midnight: Palette(
            accent: (0x35477D, 0xA9BCE8), gradientEnd: (0x232F57, 0x8498D4),
            glassTint: (0xE4E8F4, 0x141B30), background: (0xF5F7FC, 0x05070F),
            card: (0xE9EDF7, 0x131A2C), control: (0xDCE3F2, 0x1F2942),
            onAccent: (0xFFFFFF, 0x0E1526))
        case .ocean: Palette(
            accent: (0x2F5D8A, 0x94BEE0), gradientEnd: (0x21496E, 0x6E9CC6),
            glassTint: (0xE2EDF5, 0x12222F), background: (0xF4F9FC, 0x04090E),
            card: (0xE7F0F7, 0x101E29), control: (0xD8E6F0, 0x1B2E3D),
            onAccent: (0xFFFFFF, 0x0C1D2B))
        case .sunset: Palette(
            accent: (0xAC5A2C, 0xE2A87E), gradientEnd: (0x8F4A23, 0xCC8F5F),
            glassTint: (0xF4E8DE, 0x2B1D13), background: (0xFCF7F2, 0x0E0805),
            card: (0xF7ECE1, 0x241811), control: (0xEFE0D0, 0x35241A),
            onAccent: (0xFFFFFF, 0x2E1A0E))
        case .forest: Palette(
            accent: (0x2E6B4E, 0x8FBFA6), gradientEnd: (0x24543E, 0x6FA98B),
            glassTint: (0xE3EDE6, 0x16261E), background: (0xF4F8F5, 0x040A07),
            card: (0xE7F0EA, 0x101E16), control: (0xD9E7DE, 0x1B2E23),
            onAccent: (0xFFFFFF, 0x10241A))
        case .rose: Palette(
            accent: (0xA34E78, 0xDCA3BE), gradientEnd: (0x8A3F63, 0xC98CA8),
            glassTint: (0xF4E6EC, 0x2A1821), background: (0xFCF5F8, 0x0E060A),
            card: (0xF7E8EE, 0x23121B), control: (0xF0DCE6, 0x331C28),
            onAccent: (0xFFFFFF, 0x2E1421))
        case .violet: Palette(
            accent: (0x6A559C, 0xB8A6DB), gradientEnd: (0x55447F, 0x9C88C6),
            glassTint: (0xEAE6F2, 0x201A2E), background: (0xF8F6FC, 0x08060E),
            card: (0xEEEAF6, 0x1A1528), control: (0xE0D8F0, 0x28203C),
            onAccent: (0xFFFFFF, 0x211736))
        case .crimson: Palette(
            accent: (0xA63A4B, 0xDB97A1), gradientEnd: (0x8C2F3E, 0xC47A86),
            glassTint: (0xF3E4E6, 0x2A171C), background: (0xFCF5F6, 0x0E0507),
            card: (0xF7E7E9, 0x221116), control: (0xF0D9DD, 0x321A20),
            onAccent: (0xFFFFFF, 0x2E1218))
        case .teal: Palette(
            accent: (0x2C6E68, 0x86BDB6), gradientEnd: (0x235954, 0x6AA69E),
            glassTint: (0xE2EEEC, 0x142625), background: (0xF3F9F8, 0x040A09),
            card: (0xE5F0EE, 0x0F1F1E), control: (0xD5E6E3, 0x1A2E2C),
            onAccent: (0xFFFFFF, 0x0D2422))
        case .amber: Palette(
            accent: (0x96660F, 0xE3C078), gradientEnd: (0x7A520C, 0xC9A455),
            glassTint: (0xF5EDD8, 0x29200F), background: (0xFCF9F1, 0x0D0A04),
            card: (0xF7F0DC, 0x211A0D), control: (0xEFE4C6, 0x302714),
            onAccent: (0xFFFFFF, 0x2B1F08))
        }
    }

    /// Preview gradient for the Appearance picker, in the current appearance.
    func swatch(scheme: ColorScheme) -> LinearGradient {
        let pick: ((light: UInt32, dark: UInt32)) -> Color = {
            Color(uiColor: UIColor(hex: scheme == .dark ? $0.dark : $0.light))
        }
        return LinearGradient(
            colors: [pick(palette.accent), pick(palette.gradientEnd), pick(palette.glassTint)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// LastWave's surfaces, all following the chosen `WaveTheme`.
extension Color {
    /// Page background, tinted by the chosen colour theme.
    static var waveBackground: Color {
        let c = WaveTheme.current.palette.background
        return Color(light: c.light, dark: c.dark)
    }
    static var waveCard: Color {
        let c = WaveTheme.current.palette.card
        return Color(light: c.light, dark: c.dark)
    }
    /// Controls and chips, on the background or on a card.
    static var waveControl: Color {
        let c = WaveTheme.current.palette.control
        return Color(light: c.light, dark: c.dark)
    }
    /// The themed accent: near black/white by default, the theme colour when themed.
    static var waveAccent: Color {
        let accent = WaveTheme.current.palette.accent
        return Color(light: accent.light, dark: accent.dark, saturation: AccentIntensity.current.saturation)
    }
    /// Accent gradient for prominent fills and hero surfaces.
    static var waveAccentGradient: LinearGradient {
        let theme = WaveTheme.current.palette
        return LinearGradient(
            colors: [Color(light: theme.accent.light, dark: theme.accent.dark, saturation: AccentIntensity.current.saturation),
                     Color(light: theme.gradientEnd.light, dark: theme.gradientEnd.dark, saturation: AccentIntensity.current.saturation)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    /// Soft themed tint behind glass cards and banners.
    static var waveGlassTint: Color {
        let tint = WaveTheme.current.palette.glassTint
        return Color(light: tint.light, dark: tint.dark)
    }
    /// Text and symbols on `waveAccent`.
    static var waveOnAccent: Color {
        let onAccent = WaveTheme.current.palette.onAccent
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
