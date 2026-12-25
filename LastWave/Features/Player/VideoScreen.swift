import AVKit
import SwiftUI

/// A song's video, over everything else. The music waits meanwhile.
struct VideoScreen: View {
    let track: Track

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var resumesMusic = false

    var body: some View {
        let videos = services.videos
        let track = track
        LoadingView {
            try await videos.video(for: track)
        } content: { video in
            VideoPlayerView(video: video).ignoresSafeArea()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .overlay(alignment: .topTrailing) {
            // Beside the video player's own controls, which have no way out.
            Button("Close Video", systemImage: "xmark") { dismiss() }
                .buttonStyle(WaveCircleStyle(isGlass: true))
                .padding(.horizontal, Metrics.margin)
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            resumesMusic = services.player.isPlaying
            services.player.pause()
        }
        .onDisappear { if resumesMusic { services.player.resume() } }
    }
}

private struct VideoPlayerView: UIViewControllerRepresentable {
    let video: MusicVideo

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let screen = AVPlayerViewController()
        let asset = AVURLAsset(url: video.url, options: video.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": video.headers])
        screen.player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        // The lock screen belongs to the music.
        screen.updatesNowPlayingInfoCenter = false
        screen.player?.play()
        return screen
    }

    func updateUIViewController(_ screen: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ screen: AVPlayerViewController, coordinator: ()) {
        screen.player?.pause()
        screen.player = nil
    }
}
