import SwiftUI

/// Spotify-style Wrapped poster: the entry card on Stats and the share
/// card at the end of the story. Bold black type on a vivid gradient,
/// tilted top covers, the headline numbers, top artist and song.
/// Play history carries no delivered quality, so no Hi-Res share is claimed.
/// No genre data exists in listening history, so none is invented here.
struct WrappedCard: View {
    let stats: ListeningStats
    /// False inside the story finale, where "Play" would reopen the story.
    var showsPlayButton = true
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

    private var period: String {
        switch stats.range {
        case .today: "Today"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            card
                .clipShape(.rect(cornerRadius: 24, style: .continuous))
                .shadow(color: Color.waveAccent.opacity(0.35), radius: 22, y: 10)
                .onTapGesture { if showsPlayButton { showingStory = true } }
            HStack(spacing: 10) {
                if showsPlayButton {
                    Button { showingStory = true } label: {
                        Label("Play Wrapped", systemImage: "play.fill")
                            .font(.headline.weight(.black))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(Color.waveOnAccent)
                            .padding(.horizontal, 20).padding(.vertical, 12)
                            .background(Color.waveAccent, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
                if let picture {
                    let image = Image(uiImage: picture)
                    ShareLink(item: image, preview: SharePreview(title, image: image)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.headline.weight(.bold))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(Color.waveAccent)
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .background(.white.opacity(0.16), in: .capsule)
                            .overlay { Capsule().stroke(.white.opacity(0.35), lineWidth: 1) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .task(id: stats.total.plays) { draw() }
        .fullScreenCover(isPresented: $showingStory) { WrappedStoryView(stats: stats) }
    }

    private var covers: [ListeningStats.TopItem] {
        Array((stats.top[.songs] ?? []).prefix(4))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("LASTWAVE WRAPPED", systemImage: "sparkles")
                        .font(.caption.weight(.black)).tracking(1.2)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    Text("Your \(period) Wrapped")
                        .font(.system(size: 38, weight: .black, design: .rounded))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
                if !covers.isEmpty {
                    ZStack {
                        ForEach(Array(covers.enumerated()), id: \.element.id) { i, song in
                            Artwork(url: song.artworkURL, side: 52, track: song.track)
                                .rotationEffect(.degrees(Double(i - 1) * 9))
                                .offset(x: CGFloat(i) * 15 - 22, y: CGFloat(i % 2) * 10)
                                .shadow(color: .black.opacity(0.4), radius: 10, y: 6)
                        }
                    }
                    .frame(width: 96, height: 80)
                }
            }
            if stats.total.hasTime {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Int(stats.total.time / 60).formatted())
                        .font(.system(size: 54, weight: .black, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text("MINUTES LISTENED")
                        .font(.caption.weight(.black)).tracking(2)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            if let artist = stats.top[.artists]?.first {
                line("Top Artist", "\(artist.title) · \(counted(artist.plays, "play"))")
            }
            if let song = stats.top[.songs]?.first {
                line("Top Song", "\(song.title) · \(counted(song.plays, "play"))")
            }
            HStack(spacing: 22) {
                figure(stats.total.plays.formatted(), "Plays")
                figure(stats.artistCount.formatted(), "Artists")
                figure(stats.activeDays.formatted(), "Active Days")
                if stats.currentStreak.days > 1 {
                    figure("\(stats.currentStreak.days)", "Day Streak")
                }
            }
            HStack {
                if let part = stats.dayParts.max(by: { $0.value < $1.value })?.key {
                    Text("\(part.listener) · mostly \(part.title.lowercased())")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                Text("LastWave").font(.headline.weight(.black))
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { posterBackground }
        .dynamicTypeSize(.large)
    }

    /// Vivid diagonal gradient with glow orbs and poster stripes.
    private var posterBackground: some View {
        ZStack {
            LinearGradient(
                colors: [Color.waveAccent, Color.waveAccent.opacity(0.72), .black.opacity(0.55)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Canvas { context, size in
                for i in 0..<7 {
                    let x = size.width * (0.45 + Double(i) * 0.11)
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: -20))
                    path.addLine(to: CGPoint(x: x - size.height * 0.45, y: size.height + 20))
                    context.stroke(path, with: .color(.white.opacity(0.07)), lineWidth: 16)
                }
                context.fill(
                    Path(ellipseIn: CGRect(x: size.width * 0.62, y: -90, width: 240, height: 240)),
                    with: .color(.white.opacity(0.16))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: -70, y: size.height * 0.62, width: 200, height: 200)),
                    with: .color(.black.opacity(0.18))
                )
            }
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.caption2.weight(.black)).tracking(1.5)
                .foregroundStyle(.white.opacity(0.75))
            Text(value).font(.title3.weight(.black))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.title2.weight(.black)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label.uppercased())
                .font(.caption2.weight(.bold)).tracking(1)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
        }
    }

    private func draw() {
        let renderer = ImageRenderer(content: card.frame(width: 360).environment(\.colorScheme, scheme))
        renderer.scale = 3
        picture = renderer.uiImage
    }
}
