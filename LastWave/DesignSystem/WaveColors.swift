import SwiftUI
import UIKit

/// LastWave's surfaces. Neutral in both appearances: the only colour on screen comes from covers.
extension Color {
    static let waveBackground = Color(light: 0xF6F6F8, dark: 0x0C0C0E)
    static let waveCard = Color(light: 0xFFFFFF, dark: 0x161619)
    /// Controls and chips, on the background or on a card.
    static let waveControl = Color(light: 0xE9E9ED, dark: 0x232328)
    /// Same as the accent colour: near black in light mode, near white in dark mode.
    static let waveAccent = Color(light: 0x17171A, dark: 0xF4F4F6)
    /// Text and symbols on `waveAccent`.
    static let waveOnAccent = Color(light: 0xFFFFFF, dark: 0x0C0C0E)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
