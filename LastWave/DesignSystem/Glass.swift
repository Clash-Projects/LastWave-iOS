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

    /// Around glass buttons that sit close together, so that they bend the same light and flow into each other.
    @ViewBuilder
    func glassGroup() -> some View {
        if #available(iOS 26, *) { GlassEffectContainer { self } } else { self }
    }
}
