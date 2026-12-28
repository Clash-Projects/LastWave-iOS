import SwiftUI

/// Full-screen, Spotify-style Wrapped story: progress segments, tap/swipe
/// navigation, auto-advance that pauses while held, animated slides.
/// Only stream/history-reported values are shown; empty data gets one
/// graceful slide instead of fabricated numbers.
struct WrappedStoryView: View {
    let stats: ListeningStats
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var progress = 0.0
    @State private var held = false

    private enum Slide: Hashable {
        case intro, minutes, topSong, topArtist, topFive, persona, streak, finale, empty
    }

    private var slides: [Slide] {
        guard stats.total.plays > 0 else { return [.empty] }
        var result: [Slide] = [.intro, .minutes]
        if stats.top[.songs]?.first != nil { result.append(.topSong) }
        if stats.top[.artists]?.first != nil { result.append(.topArtist) }
        if (stats.top[.songs]?.count ?? 0) >= 2 || (stats.top[.artists]?.count ?? 0) >= 2 {
            result.append(.topFive)
        }
        if !stats.dayParts.isEmpty { result.append(.persona) }
        if stats.activeDays > 0 { result.append(.streak) }
        result.append(.finale)
        return result
    }

    private var slide: Slide { slides[min(index, slides.count - 1)] }
    private var isLast: Bool { index >= slides.count - 1 }

    private var period: String {
        switch stats.range {
        case .today: "Today"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var body: some View {
        ZStack {
            background
            slideView
                .id(index)
                .padding(.horizontal, 28)
                .padding(.top, 72)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Finale/empty carry real buttons (Share, Done); no tap zones there.
            if slide != .finale && slide != .empty { tapZones }
            VStack(spacing: 14) {
                segments
                HStack {
                    Label("LastWave Wrapped", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline.weight(.bold))
                            .padding(10)
                            .background(.white.opacity(0.16), in: .circle)
                    }
                    .accessibilityLabel("Close Wrapped")
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
        }
        .foregroundStyle(.white)
        .statusBarHidden()
        .gesture(
            DragGesture(minimumDistance: 60)
                .onEnded { value in
                    if value.translation.width < -60 { advance() }
                    if value.translation.width > 60 { back() }
                }
        )
        .task(id: "\(index)-\(held)") { await runTimer() }
        .sensoryFeedback(.impact(weight: .light), trigger: index)
    }

    // MARK: - Chrome

    private var segments: some View {
        HStack(spacing: 6) {
            ForEach(slides.indices, id: \.self) { i in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.3))
                        Capsule().fill(.white)
                            .frame(width: geo.size.width * fill(for: i))
                    }
                }
                .frame(height: 4)
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(for i: Int) -> Double {
        if i < index { return 1 }
        if i > index { return 0 }
        return isLast ? 1 : progress
    }

    private var tapZones: some View {
        HStack(spacing: 0) {
            zone { back() }
            zone { advance() }
        }
        .padding(.top, 90)
        .accessibilityHidden(true)
    }

    private func zone(_ action: @escaping () -> Void) -> some View {
        Color.clear
            .contentShape(.rect)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onTapGesture { action() }
            .onLongPressGesture(minimumDuration: 0.25, pressing: { pressing in
                held = pressing
            }, perform: {})
    }

    private var background: some View {
        let palettes: [[Color]] = [
            [Color.waveAccent, .purple],
            [.indigo, Color.waveAccent],
            [.pink, .orange],
            [.purple, .blue],
            [.teal, Color.waveAccent],
            [.orange, .pink],
            [.blue, .purple],
            [Color.waveAccent, .black],
            [.gray, .black],
        ]
        let colors = palettes[min(index, palettes.count - 1)]
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.white.opacity(0.14)).frame(width: 340).offset(x: 150, y: -260)
            Circle().strokeBorder(.white.opacity(0.18), lineWidth: 2).frame(width: 260).offset(x: -170, y: 300)
            Color.black.opacity(0.18)
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: index)
    }

    // MARK: - Navigation / timer

    private func advance() {
        guard !isLast else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.45)) { index += 1 }
        progress = 0
    }

    private func back() {
        guard index > 0 else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.45)) { index -= 1 }
        progress = 0
    }

    private func runTimer() async {
        guard !isLast, !held else { return }
        while progress < 1 {
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled || held { return }
            progress = min(1, progress + 0.01) // ~5 seconds per slide
        }
        advance()
    }

    // MARK: - Slides

    @ViewBuilder
    private var slideView: some View {
        switch slide {
        case .empty:
            StorySlide {
                Image(systemName: "music.note").font(.system(size: 64, weight: .bold))
                Text("Nothing played yet").waveFont(.display)
                Text("Play some songs and your Wrapped will write itself.")
                    .font(.title3).foregroundStyle(.white.opacity(0.85))
                doneButton
            }
        case .intro:
            StorySlide {
                Text("Your").font(.title.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                Text("\(period)\nWrapped").waveFont(.hero).multilineTextAlignment(.center)
                Text("\(counted(stats.total.plays, "play")) · \(counted(stats.songCount, "song")) · \(counted(stats.artistCount, "artist"))")
                    .font(.headline).foregroundStyle(.white.opacity(0.9))
                Text("Tap to continue").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
        case .minutes:
            StorySlide {
                Text("You listened for").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                if stats.total.hasTime {
                    CountUp(value: Int(stats.total.time / 60))
                    Text("minutes").waveFont(.display)
                    Text("That is \(listeningTime(stats.total.time)) of music.")
                        .font(.headline).foregroundStyle(.white.opacity(0.9))
                } else {
                    CountUp(value: stats.total.plays)
                    Text("plays").waveFont(.display)
                }
                if let change = stats.changeText {
                    glassPill(change)
                }
            }
        case .topSong:
            if let song = stats.top[.songs]?.first {
                StorySlide {
                    Text("Your top song").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    Artwork(url: song.artworkURL, side: 250, track: song.track)
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    Text(song.title).waveFont(.display).multilineTextAlignment(.center).lineLimit(3)
                    if let subtitle = song.subtitle {
                        Text(subtitle).font(.title3).foregroundStyle(.white.opacity(0.85))
                    }
                    glassPill("Played \(counted(song.plays, "time"))")
                }
            }
        case .topArtist:
            if let artist = stats.top[.artists]?.first {
                StorySlide {
                    Text("Your top artist").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    Artwork(url: artist.artworkURL, side: 230, isCircle: true)
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    Text(artist.title).waveFont(.hero).multilineTextAlignment(.center).lineLimit(2)
                    glassPill("\(counted(artist.plays, "play")) this \(period.lowercased())")
                }
            }
        case .topFive:
            StorySlide(alignment: .leading) {
                Text("Your top 5").waveFont(.display)
                if let songs = stats.top[.songs], songs.count >= 2 {
                    Text("SONGS").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.75))
                    ForEach(Array(songs.prefix(5).enumerated()), id: \.element.id) { rank, song in
                        rankRow(rank + 1, song.title, song.subtitle, song.plays)
                    }
                }
                if let artists = stats.top[.artists], artists.count >= 2 {
                    Text("ARTISTS").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.75))
                    ForEach(Array(artists.prefix(5).enumerated()), id: \.element.id) { rank, artist in
                        rankRow(rank + 1, artist.title, nil, artist.plays)
                    }
                }
            }
        case .persona:
            if let part = stats.dayParts.max(by: { $0.value < $1.value }) {
                StorySlide {
                    Image(systemName: part.key.symbol).font(.system(size: 72, weight: .bold))
                    Text("You are a").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    Text(part.key.listener).waveFont(.hero).multilineTextAlignment(.center)
                    glassPill("\(Int((part.value * 100).rounded()))% of your plays happen in the \(part.key.title.lowercased())")
                    if let hour = stats.busiestHour {
                        Text("Busiest hour: \(hourName(hour))").font(.headline).foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
        case .streak:
            StorySlide {
                Image(systemName: "flame.fill").font(.system(size: 64, weight: .bold))
                CountUp(value: stats.activeDays)
                Text("active days").waveFont(.display)
                if stats.longestStreak.days > 1 {
                    glassPill("Longest streak: \(stats.longestStreak.days) days in a row")
                }
                if stats.currentStreak.days > 1 {
                    Text("Current streak: \(stats.currentStreak.days) days")
                        .font(.headline).foregroundStyle(.white.opacity(0.9))
                }
                if let best = stats.bestDay {
                    Text("Biggest day: \(counted(best.totals.plays, "play"))")
                        .font(.headline).foregroundStyle(.white.opacity(0.9))
                }
            }
        case .finale:
            StorySlide {
                Text("That is your \(period) Wrapped").waveFont(.display).multilineTextAlignment(.center)
                WrappedCard(stats: stats)
                doneButton
            }
        }
    }

    private func rankRow(_ rank: Int, _ title: String, _ subtitle: String?, _ plays: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(rank)").waveFont(.number).frame(width: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).lineLimit(1)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Text(counted(plays, "play")).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.white.opacity(0.14), in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.22), lineWidth: 1)
        }
    }

    private func glassPill(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.white.opacity(0.16), in: .capsule)
            .overlay { Capsule().stroke(.white.opacity(0.25), lineWidth: 1) }
    }

    private var doneButton: some View {
        Button("Done") { dismiss() }
            .font(.headline.weight(.bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 34).padding(.vertical, 14)
            .background(.white, in: .capsule)
            .accessibilityLabel("Done, close Wrapped")
    }
}

/// Staggered entrance wrapper for one slide's content.
private struct StorySlide<Content: View>: View {
    var alignment: HorizontalAlignment = .center
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        VStack(alignment: alignment, spacing: 18) { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment == .center ? .center : .leading)
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.92)
            .offset(y: shown || reduceMotion ? 0 : 36)
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(duration: 0.65, bounce: 0.18)) { shown = true }
            }
    }
}

/// Big number that counts up on appear.
private struct CountUp: View {
    let value: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    var body: some View {
        Text(shown.formatted())
            .waveFont(.hero)
            .contentTransition(.numericText(value: Double(shown)))
            .task {
                guard value > 0, !reduceMotion else { shown = value; return }
                let steps = 40
                for step in 1...steps {
                    if Task.isCancelled { return }
                    let fraction = Double(step) / Double(steps)
                    withAnimation(.easeOut(duration: 0.05)) {
                        shown = Int((Double(value) * (1 - pow(1 - fraction, 3))).rounded())
                    }
                    try? await Task.sleep(for: .milliseconds(30))
                }
                shown = value
            }
            .accessibilityLabel(value.formatted())
    }
}
