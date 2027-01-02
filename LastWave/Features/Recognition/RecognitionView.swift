import SwiftUI

/// Finds out which song is playing nearby.
struct RecognitionView: View {
    private enum Stage {
        case ready, listening
        case found(RecognizedSong, Track?)
        case failed(String)
    }
    private struct Entry: Codable, Identifiable {
        var id = UUID()
        var song: RecognizedSong
        var date = Date()
    }

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("recognitionHistory") private var historyData = Data()
    @State private var stage = Stage.ready
    @State private var search: Task<Void, Never>?
    @State private var elapsed = 0.0
    @State private var revealed = false
    @State private var foundCount = 0
    @State private var failedCount = 0

    private var isListening: Bool { if case .listening = stage { true } else { false } }
    private var history: [Entry] { (try? JSONDecoder().decode([Entry].self, from: historyData)) ?? [] }

    var body: some View {
        WaveScrollPage {
            VStack(spacing: 24) {
                button
                if isListening { waveform.transition(.opacity.combined(with: .scale(scale: 0.9))) }
                Group {
                    switch stage {
                    case .ready: message("What's Playing?", "Tap the microphone and point your iPhone at the music.")
                    case .listening: message(listeningTitle, "Keep the music playing — matching as it listens.")
                    case .found(let song, let track): result(song, track)
                    case .failed(let problem):
                        VStack(spacing: 16) {
                            message("No Luck", problem)
                            Button("Try Again", systemImage: "arrow.clockwise") { listen() }
                                .buttonStyle(WavePillStyle(fillsWidth: false))
                        }
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.25), value: stageKey)
                if !history.isEmpty && !isListening { historySection }
                Text("A fingerprint of the sound is sent to Shazam. The recording itself stays on this iPhone and isn't saved.")
                    .font(.footnote).foregroundStyle(Color.waveSecondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.top, 20)
            .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.2), value: isListening)
        }
        .navigationTitle("Name a Song")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(trigger: isListening) { _, isOn in isOn ? .start : .stop }
        .sensoryFeedback(.success, trigger: foundCount)
        .sensoryFeedback(.error, trigger: failedCount)
        .onDisappear(perform: stop)
    }

    private var stageKey: Int {
        switch stage { case .ready: 0; case .listening: 1; case .found: 2; case .failed: 3 }
    }
    private var listeningTitle: String {
        elapsed < 4 ? "Listening…" : elapsed < 8 ? "Matching the fingerprint…" : "Almost there…"
    }

    private var button: some View {
        Button(isListening ? "Stop" : "Listen", systemImage: isListening ? "waveform" : "mic.fill") {
            isListening ? stop() : listen()
        }
        .buttonStyle(WaveCircleStyle(side: 168, isProminent: true))
        .symbolEffect(.variableColor.iterative, isActive: isListening && !reduceMotion)
        .scaleEffect(isListening && !reduceMotion ? 1.04 : 1)
        .background {
            if isListening && !reduceMotion {
                ForEach(0..<3, id: \.self) { ring in
                    Circle().stroke(Color.waveAccent.opacity(0.35 - Double(ring) * 0.1), lineWidth: 2)
                        .phaseAnimator([1.0, 1.45 + Double(ring) * 0.22]) { $0.scaleEffect($1).opacity(2 - $1) }
                            animation: { _ in .easeOut(duration: 1.6).delay(Double(ring) * 0.35) }
                }
            }
            if isListening {
                Circle().trim(from: 0, to: min(elapsed / 12, 1))
                    .stroke(Color.waveAccent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 196, height: 196)
                    .animation(.linear(duration: 0.15), value: elapsed)
            }
        }
        .padding(34)
    }

    private var waveform: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 4) {
                ForEach(0..<27, id: \.self) { i in
                    let wave = reduceMotion ? 0.4 : abs(sin(t * 5 + Double(i) * 0.55)) * (0.35 + 0.65 * abs(sin(t * 1.7 + Double(i))))
                    Capsule().fill(Color.waveAccentGradient)
                        .frame(width: 5, height: 8 + 44 * wave)
                }
            }.frame(height: 56)
        }
        .accessibilityHidden(true)
    }

    private func message(_ title: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Text(title).waveFont(.title).accessibilityAddTraits(.isHeader)
                .contentTransition(.opacity)
            Text(text).foregroundStyle(Color.waveSecondary)
        }.multilineTextAlignment(.center)
    }

    private func result(_ song: RecognizedSong, _ track: Track?) -> some View {
        VStack(spacing: 14) {
            Artwork(url: song.artworkURL ?? track?.artworkURL, side: Metrics.cardArtwork)
                .scaleEffect(revealed || reduceMotion ? 1 : 0.6)
                .rotationEffect(.degrees(revealed || reduceMotion ? 0 : -8))
                .shadow(color: Color.waveAccent.opacity(0.35), radius: revealed ? 24 : 0, y: 10)
            message(song.title, [song.artist, song.album].compactMap(\.self).joined(separator: " • "))
                .opacity(revealed || reduceMotion ? 1 : 0).offset(y: revealed || reduceMotion ? 0 : 14)
            if let track {
                HStack(spacing: 12) {
                    Button("Play", systemImage: "play.fill") { services.player.play([track], startingAt: 0) }
                        .buttonStyle(WavePillStyle(fillsWidth: true))
                    Button(services.library.isLiked(track.id) ? "Liked" : "Like",
                           systemImage: services.library.isLiked(track.id) ? "heart.fill" : "heart") {
                        services.library.setLiked(track, !services.library.isLiked(track.id))
                    }.buttonStyle(WavePillStyle(fillsWidth: false))
                }
                .opacity(revealed || reduceMotion ? 1 : 0).offset(y: revealed || reduceMotion ? 0 : 18)
            } else {
                Text("YouTube Music doesn't seem to have this song.").foregroundStyle(Color.waveSecondary)
            }
            Button("Listen Again", systemImage: "mic.fill") { listen() }
                .buttonStyle(WavePillStyle(fillsWidth: false))
        }
        .padding(20).liquidGlassCard(radius: 24)
        .onAppear {
            revealed = false
            withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.35).delay(0.05)) { revealed = true }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recently Named").fontWeight(.semibold)
                Spacer()
                Button("Clear") { historyData = Data() }.font(.footnote)
            }
            ForEach(history.prefix(8)) { entry in
                Button { replay(entry.song) } label: {
                    HStack(spacing: 12) {
                        Artwork(url: entry.song.artworkURL, side: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.song.title).fontWeight(.semibold).lineLimit(1)
                            Text(entry.song.artist).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill").foregroundStyle(Color.waveAccent)
                    }.padding(.vertical, 4)
                }.buttonStyle(.plain)
            }
        }.padding(16).liquidGlassCard(radius: 20)
    }

    private func replay(_ song: RecognizedSong) {
        search = Task {
            let track = try? await SongFinder(catalog: services.catalog)
                .find(ImportedRow(title: song.title, artist: song.artist, album: song.album))
            if let track, !Task.isCancelled { services.player.play([track], startingAt: 0) }
        }
    }

    private func listen() {
        services.player.pause()
        elapsed = 0; revealed = false
        withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.25)) { stage = .listening }
        search = Task {
            let ticker = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(120))
                    elapsed += 0.12
                }
            }
            defer { ticker.cancel() }
            do {
                let song = try await services.recognizer.recognize()
                let track = try? await SongFinder(catalog: services.catalog)
                    .find(ImportedRow(title: song.title, artist: song.artist, album: song.album))
                if !Task.isCancelled {
                    save(song); foundCount += 1
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.3)) { stage = .found(song, track) }
                }
            } catch {
                if !Task.isCancelled {
                    failedCount += 1
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.2)) { stage = .failed(error.localizedDescription) }
                }
            }
        }
    }

    private func save(_ song: RecognizedSong) {
        var entries = history.filter { $0.song != song }
        entries.insert(Entry(song: song), at: 0)
        historyData = (try? JSONEncoder().encode(Array(entries.prefix(20)))) ?? Data()
    }

    private func stop() {
        search?.cancel()
        if isListening { stage = .ready }
    }
}
