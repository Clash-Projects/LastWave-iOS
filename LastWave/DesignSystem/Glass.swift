import SwiftUI

extension View {
    /// Liquid Glass on iOS 26, system material before it. Only for controls that float over content, never for content itself.
    @ViewBuilder
    func floatingGlass(in shape: some Shape, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay { shape.stroke(.primary.opacity(0.08), lineWidth: 0.5) }
        }
    }

    /// The main action of a screen, for example Play on an album.
    func prominentAction() -> some View { buttonStyle(WavePillStyle()) }

    /// The action beside the main one, for example Shuffle.
    func secondaryAction() -> some View { buttonStyle(WavePillStyle(isProminent: false)) }
}
