import SwiftUI

extension View {
    /// The main action of a screen, for example Play on an album.
    func prominentAction() -> some View { buttonStyle(WavePillStyle()) }

    /// The action beside the main one, for example Shuffle.
    func secondaryAction() -> some View { buttonStyle(WavePillStyle(isProminent: false)) }

    /// Apple's Liquid Glass, only for what floats over content: bars, the search field and round buttons. A plain fill before iOS 26.
    @ViewBuilder
    func liquidGlass(or fill: Color) -> some View {
        if #available(iOS 26, *) { glassEffect(.regular.interactive(), in: .capsule) } else { background(fill, in: .capsule) }
    }

    /// A liquid-glass card: real Liquid Glass on iOS 26, a calm tinted
    /// surface before it. For hero and grouped cards, never for rows.
    @ViewBuilder
    func liquidGlassCard(radius: CGFloat = 16) -> some View {
        if #available(iOS 26, *) {
            background(Color.waveGlassTint.opacity(0.55), in: .rect(cornerRadius: radius, style: .continuous))
                .glassEffect(.regular, in: .rect(cornerRadius: radius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
        } else {
            background(Color.waveCard, in: .rect(cornerRadius: radius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(0.06), lineWidth: 0.5) }
        }
    }

    /// Around glass buttons that sit close together, so that they bend the same light and flow into each other.
    @ViewBuilder
    func glassGroup() -> some View {
        if #available(iOS 26, *) { GlassEffectContainer { self } } else { self }
    }
}
