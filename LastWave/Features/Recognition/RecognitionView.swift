import SwiftUI

/// Finds out which song is playing nearby.
struct RecognitionView: View {
    private enum Stage {
        case ready, listening
        /// The track is nil when YouTube Music doesn't have the song.
        case found(RecognizedSong, Track?)
        case failed(String)
    }

    @Environment(AppServices.self) private var services
    @State private var stage = Stage.ready
    @State private var search: Task<Void, Never>?

    private var isListening: Bool { if case .listening = stage { true } else { false } }

    var body: some View {
        WaveScrollPage {
            VStack(spacing: Metrics.sectionGap) {
                button
                switch stage {
                case .ready:
                    message("What's Playing?", "Tap the microphone and point your iPhone at the music.")
                case .listening:
                    message("Listening", "This takes up to 12 seconds.")
                case .found(let song, let track):
                    result(song, track)
                case .failed(let problem):
                    message("No Luck", problem)
                }
                Text("A fingerprint of the sound is sent to Shazam. The recording itself stays on this iPhone and isn't saved.")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Metrics.sectionGap)
        }
        .navigationTitle("Name a Song")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(trigger: isListening) { _, isOn in isOn ? .start : .stop }
        .onDisappear(perform: stop)
    }

    private var button: some View {
        Button(isListening ? "Stop" : "Listen", systemImage: isListening ? "waveform" : "mic.fill") { isListening ? stop() : listen() }
            .buttonStyle(WaveCircleStyle(side: 160, isProminent: true))
            .symbolEffect(.variableColor.iterative, isActive: isListening)
            .background {
                if isListening {
                    Circle().fill(Color.waveAccent.opacity(0.15))
                        .phaseAnimator([1.0, 1.35]) { $0.scaleEffect($1) } animation: { _ in .easeInOut(duration: 0.9) }
                }
            }
            .padding(28)
    }

    private func message(_ title: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Text(title).waveFont(.title).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(Color.waveSecondary)
        }
        .multilineTextAlignment(.center)
    }

    private func result(_ song: RecognizedSong, _ track: Track?) -> some View {
        VStack(spacing: 12) {
            Artwork(url: song.artworkURL ?? track?.artworkURL, side: Metrics.cardArtwork)
            message(song.title, [song.artist, song.album].compactMap(\.self).joined(separator: " • "))
            if let track {
                Button("Play", systemImage: "play.fill") { services.player.play([track], startingAt: 0) }
                    .buttonStyle(WavePillStyle(fillsWidth: true))
                TrackRow(track: track) { services.player.play([track], startingAt: 0) }.connectedRow(index: 0, count: 1)
            } else {
                Text("YouTube Music doesn't seem to have this song.").foregroundStyle(Color.waveSecondary)
            }
        }
    }

    private func listen() {
        // The app would hear itself.
        services.player.pause()
        stage = .listening
        search = Task {
            do {
                let song = try await services.recognizer.recognize()
                let row = ImportedRow(title: song.title, artist: song.artist, album: song.album)
                let track = try? await SongFinder(catalog: services.catalog).find(row)
                if !Task.isCancelled { stage = .found(song, track) }
            } catch {
                if !Task.isCancelled { stage = .failed(error.localizedDescription) }
            }
        }
    }

    private func stop() {
        search?.cancel()
        if isListening { stage = .ready }
    }
}
