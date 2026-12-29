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

/// The magic behind every page, Home-style: the theme's colours as a slow
/// breathing gradient with two blurred orbs, melting into the page.
/// Full-bleed to the physical top edge under the status bar; still under
/// Reduce Motion, no orbs under Reduce Transparency.
struct ThemeBackdrop: View {
    var height: CGFloat = 560

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var drift = false

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color.waveAccent.opacity(scheme == .dark ? 0.34 : 0.20),
                    Color.waveGlassTint.opacity(scheme == .dark ? 0.55 : 0.65),
                    Color.waveBackground.opacity(0),
                ],
                startPoint: drift ? .topTrailing : .topLeading,
                endPoint: .bottom
            )
            if !reduceTransparency {
                Circle()
                    .fill(Color.waveAccent.opacity(scheme == .dark ? 0.22 : 0.14))
                    .frame(width: 300, height: 300)
                    .blur(radius: 70)
                    .offset(x: drift ? 90 : -70, y: -150)
                Circle()
                    .fill(Color.waveGlassTint.opacity(0.8))
                    .frame(width: 240, height: 240)
                    .blur(radius: 60)
                    .offset(x: drift ? -110 : 80, y: -90)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        // Rasterise the blurred orbs once; the drift then only moves a
        // finished bitmap instead of re-blurring 300pt circles every frame
        // on every tab, and a theme change re-renders it exactly once.
        .drawingGroup()
        .mask {
            LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

extension View {
    /// Themed page surface: theme background plus the breathing hero
    /// gradient running full-bleed under the status bar.
    func themePageBackdrop(height: CGFloat = 560) -> some View {
        background(alignment: .top) {
            ZStack(alignment: .top) {
                Color.waveBackground
                ThemeBackdrop(height: height)
            }
            .ignoresSafeArea(.container, edges: [.top, .horizontal])
        }
    }
}
