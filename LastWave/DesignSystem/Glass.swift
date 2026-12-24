import SwiftUI

extension View {
    /// The main action of a screen, for example Play on an album.
    func prominentAction() -> some View { buttonStyle(WavePillStyle()) }

    /// The action beside the main one, for example Shuffle.
    func secondaryAction() -> some View { buttonStyle(WavePillStyle(isProminent: false)) }
}
