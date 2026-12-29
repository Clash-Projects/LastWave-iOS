import AVFoundation
import SwiftUI
import UIKit

/// Plays a silent loop. Shows nothing until its first picture is there, so that the cover stays until then.
struct CanvasView: UIViewRepresentable {
    let canvas: CanvasLoop
    let isPlaying: Bool
    /// Frameless player: even a square loop fills the whole screen, cropped, like Spotify Canvas.
    var fillsScreen = false
    let onReady: @MainActor () -> Void

    func makeUIView(context: Context) -> LoopView { LoopView(canvas: canvas, fillsScreen: fillsScreen, onReady: onReady) }

    func updateUIView(_ view: LoopView, context: Context) {
        if isPlaying { view.player.play() } else { view.player.pause() }
    }

    static func dismantleUIView(_ view: LoopView, coordinator: ()) { view.stop() }

    final class LoopView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }

        let player: AVPlayer
        private var readiness: NSKeyValueObservation?
        private var endObserver: (any NSObjectProtocol)?

        init(canvas: CanvasLoop, fillsScreen: Bool = false, onReady: @escaping @MainActor () -> Void) {
            // Decoration must not cost anything in Low Data Mode.
            let asset = AVURLAsset(url: canvas.url, options: [AVURLAssetAllowsConstrainedNetworkAccessKey: false])
            let item = AVPlayerItem(asset: asset)
            item.preferredPeakBitRate = 3_000_000
            player = AVPlayer(playerItem: item)
            super.init(frame: .zero)
            player.isMuted = true
            player.allowsExternalPlayback = false
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.actionAtItemEnd = .none
            isUserInteractionEnabled = false
            guard let layer = layer as? AVPlayerLayer else { return }
            layer.player = player
            // Square loops replace a cover and keep all of it; tall ones, and
            // any loop in the frameless player, fill the screen edge to edge.
            layer.videoGravity = canvas.isTall || fillsScreen ? .resizeAspectFill : .resize
            readiness = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
                let isReady = layer.isReadyForDisplay
                Task { @MainActor in if isReady { onReady() } }
            }
            endObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
            ) { @Sendable [weak self] _ in
                MainActor.assumeIsolated { self?.restart() }
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Not made from a storyboard") }

        private func restart() { player.seek(to: .zero) }

        func stop() {
            endObserver.map(NotificationCenter.default.removeObserver)
            endObserver = nil
            readiness = nil
            player.replaceCurrentItem(with: nil)
        }
    }
}
