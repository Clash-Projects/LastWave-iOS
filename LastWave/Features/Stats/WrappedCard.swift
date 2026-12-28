import SwiftUI

/// A shareable summary of the period on screen: top artist and song, time,
/// plays, active days, streak, and when listening happens most.
/// Play history carries no delivered quality, so no Hi-Res share is claimed.
struct WrappedCard: View {
    let stats: ListeningStats
    @Environment(\.colorScheme) private var scheme
    @State private var picture: UIImage?
    @State private var showingStory = false

    private var title: String {
        switch stats.range {
        case .today: "Today Wrapped"
        case .week: "Your Week Wrapped"
        case .month: "Your Month Wrapped"
        case .year: "Your Year Wrapped"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: "sparkles").waveFont(.section)
                Spacer(minLength: 0)
                Button { showingStory = true } label: { Label("Play Wrapped", systemImage: "play.fill") }.foregroundStyle(Color.waveAccent)
                if let picture {
                    let image = Image(uiImage: picture)
                    ShareLink(item: image, preview: SharePreview(title, image: image)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .foregroundStyle(Color.waveAccent)
                }
            }
            card
                .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                .onTapGesture { showingStory = true }
        }
        .task(id: stats.total.plays) { draw() }
        .fullScreenCover(isPresented: $showingStory) { WrappedStoryView(stats: stats) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).waveFont(.display).foregroundStyle(Color.waveOnAccent)
            if let artist = stats.top[.artists]?.first {
                line("Top Artist", "\(artist.title) · \(counted(artist.plays, "play"))")
            }
            if let song = stats.top[.songs]?.first {
                line("Top Song", "\(song.title) · \(counted(song.plays, "play"))")
            }
            HStack(spacing: 20) {
                figure(listeningTime(stats.total.time), "Listening")
                figure(stats.total.plays.formatted(), "Plays")
                figure(stats.activeDays.formatted(), "Active Days")
            }
            if stats.currentStreak.days > 1 {
                line("Streak", "\(stats.currentStreak.days) days in a row")
            }
            if let part = stats.dayParts.max(by: { $0.value < $1.value })?.key {
                line("Mostly", "\(part.title) · \(part.listener)")
            }
            Text("LastWave").waveFont(.label).foregroundStyle(Color.waveOnAccent.opacity(0.8))
        }
        .foregroundStyle(Color.waveOnAccent)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color.waveAccent, Color.waveAccent.opacity(0.55)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        )
        .dynamicTypeSize(.large)
    }

    private func line(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(Color.waveOnAccent.opacity(0.75))
            Text(value).font(.headline).lineLimit(2)
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).waveFont(.section)
            Text(label).font(.caption).foregroundStyle(Color.waveOnAccent.opacity(0.75))
        }
    }

    private func draw() {
        let renderer = ImageRenderer(content: card.frame(width: 360).environment(\.colorScheme, scheme))
        renderer.scale = 3
        picture = renderer.uiImage
    }
}
