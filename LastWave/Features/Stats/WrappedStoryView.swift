import SwiftUI

/// Extravagant Spotify-style Wrapped: music-backed story with animated
/// mesh backgrounds, particles, confetti, mosaic, vinyl, countdown reveal.
/// Music: opening queues your top tracks; closing restores prior playback.
struct WrappedStoryView: View {
    let stats: ListeningStats
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var progress = 0.0
    @State private var held = false
    @State private var muted = false
    @State private var startedMusic = false
    @State private var previousTracks: [Track] = []
    @State private var previousIndex = 0
    @State private var previousPosition: TimeInterval = 0
    @State private var wasPlaying = false
    @State private var revealed = 0

    private enum Slide: Hashable {
        case intro, minutes, mosaic, topSong, vinyl, topArtist, topArtists, topAlbums, countdown, persona, streak, busiest, finale, empty
    }

    private var topTracks: [Track] { (stats.top[.songs] ?? []).compactMap(\.track) }

    private var slides: [Slide] {
        guard stats.total.plays > 0 else { return [.empty] }
        var r: [Slide] = [.intro, .minutes]
        if (stats.top[.songs]?.count ?? 0) >= 4 { r.append(.mosaic) }
        if stats.top[.songs]?.first != nil { r.append(.topSong); r.append(.vinyl) }
        if stats.top[.artists]?.first != nil { r.append(.topArtist) }
        if (stats.top[.artists]?.count ?? 0) >= 2 { r.append(.topArtists) }
        if (stats.top[.albums]?.count ?? 0) >= 2 { r.append(.topAlbums) }
        if (stats.top[.songs]?.count ?? 0) >= 2 { r.append(.countdown) }
        if !stats.dayParts.isEmpty { r.append(.persona) }
        if stats.activeDays > 0 { r.append(.streak) }
        if stats.bestDay != nil { r.append(.busiest) }
        r.append(.finale)
        return r
    }

    private var slide: Slide { slides[min(index, slides.count - 1)] }

    /// Spotify-Wrapped-style vivid palette per slide, white ink throughout.
    private var palette: [Color] {
        switch slide {
        case .intro, .finale, .empty:
            [Color(red: 0.85, green: 0.10, blue: 0.45), Color(red: 0.45, green: 0.08, blue: 0.75), Color(red: 0.10, green: 0.03, blue: 0.28)]
        case .minutes:
            [Color(red: 0.05, green: 0.45, blue: 0.85), Color(red: 0.10, green: 0.15, blue: 0.65), Color(red: 0.03, green: 0.05, blue: 0.30)]
        case .mosaic:
            [Color(red: 0.95, green: 0.45, blue: 0.05), Color(red: 0.85, green: 0.12, blue: 0.25), Color(red: 0.35, green: 0.04, blue: 0.18)]
        case .topSong, .vinyl:
            [Color(red: 0.55, green: 0.10, blue: 0.90), Color(red: 0.90, green: 0.15, blue: 0.55), Color(red: 0.18, green: 0.04, blue: 0.38)]
        case .topArtist, .topArtists:
            [Color(red: 0.02, green: 0.55, blue: 0.42), Color(red: 0.04, green: 0.35, blue: 0.55), Color(red: 0.02, green: 0.14, blue: 0.24)]
        case .topAlbums:
            [Color(red: 0.90, green: 0.62, blue: 0.04), Color(red: 0.88, green: 0.30, blue: 0.06), Color(red: 0.38, green: 0.10, blue: 0.04)]
        case .countdown:
            [Color(red: 0.08, green: 0.65, blue: 0.30), Color(red: 0.05, green: 0.42, blue: 0.55), Color(red: 0.02, green: 0.18, blue: 0.22)]
        case .persona:
            [Color(red: 0.30, green: 0.12, blue: 0.80), Color(red: 0.08, green: 0.25, blue: 0.70), Color(red: 0.05, green: 0.05, blue: 0.30)]
        case .streak, .busiest:
            [Color(red: 0.92, green: 0.25, blue: 0.08), Color(red: 0.75, green: 0.08, blue: 0.35), Color(red: 0.30, green: 0.03, blue: 0.16)]
        }
    }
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
        GeometryReader { geo in
        // Fit scale: design canvas 390x844; shrink type/artwork on smaller
        // phones (SE 375x667 -> 0.79) so no slide overflows the viewport.
        let fit = min(1, max(0.68, min(geo.size.width / 390, geo.size.height / 844)))
        ZStack {
            AnimatedBackdrop(colors: palette, reduceMotion: reduceMotion)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: index)
            if slide == .finale || slide == .topSong { Confetti(reduceMotion: reduceMotion) }
            slideView(fit: fit).id(index)
                .padding(.horizontal, 22)
                .padding(.top, 92 * fit + 8)
                .padding(.bottom, 66 * fit + 8)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            if slide != .finale && slide != .empty { tapZones }
            VStack(spacing: 12) {
                segments
                HStack(spacing: 10) {
                    Label("LastWave Wrapped", systemImage: "sparkles").font(.subheadline.weight(.black))
                    Spacer()
                    if !topTracks.isEmpty {
                        Button { toggleMute() } label: {
                            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.headline.weight(.bold)).padding(10)
                                .background(.white.opacity(0.18), in: .circle)
                        }.accessibilityLabel(muted ? "Unmute Wrapped music" : "Mute Wrapped music")
                    }
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline.weight(.bold)).padding(10)
                            .background(.white.opacity(0.18), in: .circle)
                    }.accessibilityLabel("Close Wrapped")
                }
                Spacer()
                if let current = services.player.current, !muted {
                    HStack(spacing: 8) {
                        Image(systemName: "music.note").font(.caption.weight(.bold))
                        Text(current.title).font(.caption.weight(.bold)).lineLimit(1).truncationMode(.tail)
                        EqualizerBars()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: geo.size.width - 40)
                    .background(.black.opacity(0.28), in: .capsule)
                    .overlay { Capsule().stroke(.white.opacity(0.25), lineWidth: 1) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 18)
        }
        .foregroundStyle(.white)
        .statusBarHidden()
        .gesture(DragGesture(minimumDistance: 60).onEnded { v in
            if v.translation.width < -60 { advance() }
            if v.translation.width > 60 { back() }
        })
        .task(id: "\(index)-\(held)") { await runTimer() }
        .task(id: index) { await revealCountdown() }
        .sensoryFeedback(.impact(weight: .medium), trigger: index)
        .onAppear { startMusic() }
        .onDisappear { restoreMusic() }
        }
    }

    // MARK: Music

    private func startMusic() {
        guard !startedMusic, !topTracks.isEmpty else { return }
        startedMusic = true
        let player = services.player
        previousTracks = player.queue.map(\.track)
        previousIndex = player.currentIndex ?? 0
        previousPosition = player.position
        wasPlaying = player.isPlaying
        player.play(Array(topTracks.prefix(5)), startingAt: 0)
    }

    private func restoreMusic() {
        guard startedMusic else { return }
        let player = services.player
        if previousTracks.isEmpty {
            player.pause()
        } else {
            player.play(previousTracks, startingAt: min(previousIndex, previousTracks.count - 1))
            if previousPosition > 1 { player.seek(to: previousPosition) }
            if !wasPlaying { player.pause() }
        }
        startedMusic = false
    }

    private func toggleMute() {
        muted.toggle()
        if muted { services.player.pause() } else { services.player.resume() }
    }

    // MARK: Chrome / navigation

    private var segments: some View {
        HStack(spacing: 5) {
            ForEach(slides.indices, id: \.self) { i in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.3))
                        Capsule().fill(.white).frame(width: geo.size.width * (i < index ? 1 : i > index ? 0 : isLast ? 1 : progress))
                    }
                }.frame(height: 4)
            }
        }.accessibilityHidden(true)
    }

    private var tapZones: some View {
        HStack(spacing: 0) { zone { back() }; zone { advance() } }
            .padding(.top, 96).accessibilityHidden(true)
    }

    private func zone(_ action: @escaping () -> Void) -> some View {
        Color.clear.contentShape(.rect)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onTapGesture { action() }
            .onLongPressGesture(minimumDuration: 0.25, pressing: { held = $0 }, perform: {})
    }

    private func advance() {
        guard !isLast else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.22)) { index += 1 }
        progress = 0
    }

    private func back() {
        guard index > 0 else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.22)) { index -= 1 }
        progress = 0
    }

    private func runTimer() async {
        guard !isLast, !held else { return }
        let duration = (slide == .countdown || slide == .topArtists) ? 8.0 : 5.5
        while progress < 1 {
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled || held { return }
            progress = min(1, progress + 0.05 / duration)
        }
        advance()
    }

    private func revealCountdown() async {
        revealed = 0
        guard slide == .countdown || slide == .topArtists else { return }
        let count = min(5, (slide == .countdown ? stats.top[.songs] : stats.top[.artists])?.count ?? 0)
        for step in 1...max(count, 1) {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 60 : 850))
            if Task.isCancelled { return }
            withAnimation(.spring(duration: 0.55, bounce: 0.3)) { revealed = step }
        }
    }

    // MARK: Slides

    @ViewBuilder private func slideView(fit: CGFloat) -> some View {
        switch slide {
        case .empty:
            StorySlide(spacing: 18 * fit, scrollable: true) {
                Image(systemName: "music.note").font(.system(size: 66 * fit, weight: .black))
                giant("Nothing\nyet", fit: fit)
                Text("Play some songs and your Wrapped will write itself.").font(.title3)
                doneButton
            }
        case .intro:
            StorySlide(alignment: .leading, spacing: 18 * fit) {
                Marquee(text: "YOUR \(period.uppercased()) WRAPPED • LASTWAVE • ")
                giant("Your\n\(period)\nWrapped", fit: fit, alignment: .leading)
                glassPill("\(counted(stats.total.plays, "play")) · \(counted(stats.songCount, "song")) · \(counted(stats.artistCount, "artist"))")
                if !topTracks.isEmpty {
                    Label("Sound on — your top songs are playing", systemImage: "speaker.wave.2.fill")
                        .font(.headline).multilineTextAlignment(.center)
                        .lineLimit(2).minimumScaleFactor(0.75)
                }
                glassPill("Tap to continue — hold to pause")
            }
        case .minutes:
            StorySlide(alignment: .leading, spacing: 18 * fit) {
                eyebrow("You listened for")
                if stats.total.hasTime {
                    CountUp(value: Int(stats.total.time / 60), size: 92 * fit)
                    giant("minutes", fit: fit, alignment: .leading)
                    Text("That is \(listeningTime(stats.total.time)) of music.").font(.title3.weight(.semibold))
                    if stats.total.time >= 86_400 {
                        glassPill("Nearly \(String(format: "%.1f", stats.total.time / 86_400)) full days of listening")
                    }
                } else {
                    CountUp(value: stats.total.plays, size: 92 * fit)
                    giant("plays", fit: fit)
                }
                if let change = stats.changeText { glassPill(change) }
            }
        case .mosaic:
            StorySlide(spacing: 18 * fit) {
                eyebrow("The covers of your \(period.lowercased())")
                let songs = Array((stats.top[.songs] ?? []).prefix(9))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                        Artwork(url: song.artworkURL, track: song.track)
                            .rotationEffect(.degrees(i % 2 == 0 ? -2 : 2))
                            .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                    }
                }
                glassPill("Your most-played artwork, all in one place")
            }
        case .topSong:
            if let song = stats.top[.songs]?.first {
                StorySlide(spacing: 18 * fit) {
                    eyebrow("Your number one song")
                    Artwork(url: song.artworkURL, side: 258 * fit, track: song.track)
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
                    giant(song.title, fit: fit)
                    if let subtitle = song.subtitle { Text(subtitle).font(.title2.weight(.semibold)) }
                    glassPill("Played \(counted(song.plays, "time")) — and playing right now")
                }
            }
        case .vinyl:
            if let song = stats.top[.songs]?.first {
                StorySlide(spacing: 18 * fit) {
                    eyebrow("On repeat, on vinyl")
                    VinylArtwork(url: song.artworkURL, track: song.track, spinning: !muted && !reduceMotion, diameter: 284 * fit)
                    Text(song.title).font(.title.weight(.black)).multilineTextAlignment(.center).lineLimit(2)
                    glassPill("Side A: your \(period.lowercased())")
                }
            }
        case .topArtist:
            if let artist = stats.top[.artists]?.first {
                StorySlide(spacing: 18 * fit) {
                    eyebrow("Your top artist")
                    Artwork(url: artist.artworkURL, side: 228 * fit, isCircle: true)
                        .overlay { Circle().stroke(.white.opacity(0.5), lineWidth: 3) }
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
                    giant(artist.title, fit: fit)
                    glassPill("\(counted(artist.plays, "play")) this \(period.lowercased())")
                }
            }
        case .topArtists:
            StorySlide(alignment: .leading, spacing: 14 * fit) {
                eyebrow("The artists you kept coming back to")
                giant("Top Artists", fit: fit, alignment: .leading)
                let artists = Array((stats.top[.artists] ?? []).prefix(5))
                ForEach(Array(artists.enumerated()), id: \.element.id) { rank, artist in
                    if rank < revealed {
                        rankRow(rank + 1, artist, fit: fit, isCircle: true)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
                if revealed < artists.count {
                    Text("Revealing…").font(.headline).foregroundStyle(.white.opacity(0.8))
                }
            }
        case .topAlbums:
            StorySlide(alignment: .leading, spacing: 16 * fit) {
                eyebrow("Albums on heavy rotation")
                giant("Top Albums", fit: fit, alignment: .leading)
                let albums = Array((stats.top[.albums] ?? []).prefix(4))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 2), spacing: 16) {
                    ForEach(Array(albums.enumerated()), id: \.element.id) { i, album in
                        VStack(alignment: .leading, spacing: 6) {
                            Artwork(url: album.artworkURL, side: 150 * fit, track: album.track)
                                .rotationEffect(.degrees(i % 2 == 0 ? -1.5 : 1.5))
                                .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
                            Text("\(i + 1). \(album.title)")
                                .font(.headline.weight(.black)).lineLimit(1)
                            Text(counted(album.plays, "play"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                }
            }
        case .countdown:
            StorySlide(alignment: .leading, spacing: 14 * fit) {
                eyebrow("The countdown")
                giant("Top 5", fit: fit)
                let songs = Array((stats.top[.songs] ?? []).prefix(5))
                ForEach(Array(songs.enumerated()), id: \.element.id) { rank, song in
                    if rank < revealed {
                        rankRow(rank + 1, song, fit: fit)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                if revealed < songs.count {
                    Text("Revealing…").font(.headline).foregroundStyle(.white.opacity(0.8))
                }
            }
        case .persona:
            if let part = stats.dayParts.max(by: { $0.value < $1.value }) {
                StorySlide(spacing: 18 * fit) {
                    Image(systemName: part.key.symbol).font(.system(size: 76 * fit, weight: .black))
                    eyebrow("You are a")
                    giant(part.key.listener, fit: fit)
                    glassPill("\(Int((part.value * 100).rounded()))% of plays in the \(part.key.title.lowercased())")
                    if let hour = stats.busiestHour {
                        Text("Busiest hour: \(hourName(hour))").font(.title3.weight(.semibold))
                    }
                }
            }
        case .streak:
            StorySlide(spacing: 18 * fit) {
                Image(systemName: "flame.fill").font(.system(size: 66 * fit, weight: .black))
                CountUp(value: stats.activeDays, size: 92 * fit)
                giant("active\ndays", fit: fit)
                if stats.longestStreak.days > 1 { glassPill("Longest streak: \(stats.longestStreak.days) days") }
                if stats.currentStreak.days > 1 {
                    Text("Current streak: \(stats.currentStreak.days) days").font(.title3.weight(.semibold))
                }
            }
        case .busiest:
            if let best = stats.bestDay {
                StorySlide(spacing: 18 * fit) {
                    eyebrow("Your biggest listening day")
                    CountUp(value: best.totals.plays, size: 92 * fit)
                    giant("plays\nin a day", fit: fit)
                    glassPill(best.start.formatted(date: .complete, time: .omitted))
                }
            }
        case .finale:
            StorySlide(spacing: 18 * fit, scrollable: true) {
                Marquee(text: "THAT'S A WRAP • SHARE IT • ")
                giant("That's\na wrap", fit: fit)
                WrappedCard(stats: stats, showsPlayButton: false)
                doneButton
            }
        }
    }

    private func giant(_ text: String, fit: CGFloat = 1, alignment: TextAlignment = .center) -> some View {
        Text(text)
            .font(.system(size: 60 * fit, weight: .black, design: .rounded))
            .multilineTextAlignment(alignment)
            .lineLimit(3)
            .minimumScaleFactor(0.4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .center)
            .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.subheadline.weight(.black))
            .tracking(2)
            .multilineTextAlignment(.center)
            .lineLimit(2).minimumScaleFactor(0.65)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(.black.opacity(0.55), in: .capsule)
            .overlay { Capsule().stroke(.white.opacity(0.35), lineWidth: 1) }
    }

    private func rankRow(_ rank: Int, _ song: ListeningStats.TopItem, fit: CGFloat = 1, isCircle: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text("\(rank)").font(.system(size: 32 * fit, weight: .black, design: .rounded)).frame(width: 36 * fit)
            Artwork(url: song.artworkURL, side: 50 * fit, isCircle: isCircle, track: song.track)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.headline).lineLimit(1)
                if let subtitle = song.subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Text(counted(song.plays, "play")).font(.subheadline.weight(.bold))
        }
        .padding(.horizontal, 14).padding(.vertical, 8 * fit)
        .background(.white.opacity(0.16), in: .rect(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.28), lineWidth: 1) }
    }

    private func glassPill(_ text: String) -> some View {
        Text(text).font(.headline).multilineTextAlignment(.center)
            .lineLimit(3).minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.white.opacity(0.18), in: .capsule)
            .overlay { Capsule().stroke(.white.opacity(0.3), lineWidth: 1) }
    }

    private var doneButton: some View {
        Button("Done") { dismiss() }
            .font(.headline.weight(.black)).foregroundStyle(.black)
            .padding(.horizontal, 38).padding(.vertical, 15)
            .background(.white, in: .capsule)
    }
}

// MARK: - Animated pieces

private struct AnimatedBackdrop: View {
    let colors: [Color]
    let reduceMotion: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30.0)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                // Slow breathing diagonal: gradient endpoints drift.
                let drift = reduceMotion ? 0 : sin(t * 0.25) * size.width * 0.35
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(Gradient(colors: colors),
                                                   startPoint: CGPoint(x: drift, y: 0),
                                                   endPoint: CGPoint(x: size.width - drift, y: size.height)))
                // Drifting glow orbs + floating particles.
                for i in 0..<46 {
                    let fx = fract(sin(Double(i) * 12.9898) * 43758.5453)
                    let fy = fract(sin(Double(i) * 78.233) * 12543.21)
                    let drift = reduceMotion ? 0 : sin(t * 0.35 + Double(i)) * 14
                    let rise = reduceMotion ? 0 : (t * (6 + Double(i % 5) * 2)).truncatingRemainder(dividingBy: size.height + 40)
                    let x = fx * size.width + drift
                    var y = fy * size.height - rise
                    if y < -20 { y += size.height + 40 }
                    let r = i < 7 ? 52.0 + Double(i * 9) : 2.0 + Double(i % 4)
                    let opacity = i < 7 ? 0.14 : 0.5
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(opacity)))
                }
            }
            .overlay(Color.black.opacity(0.16))
        }
        .ignoresSafeArea()
    }
    private func fract(_ v: Double) -> Double { v - floor(v) }
}

private struct Confetti: View {
    let reduceMotion: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30.0)) { timeline in
            let t = reduceMotion ? 2.0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                for i in 0..<90 {
                    let fx = fract(sin(Double(i) * 91.7) * 24634.6)
                    let speed = 55 + Double(i % 7) * 16
                    let y = (t * speed + Double(i * 47)).truncatingRemainder(dividingBy: size.height + 30) - 15
                    let x = fx * size.width + sin(t * 2 + Double(i)) * 18
                    let hue = fract(Double(i) * 0.618)
                    let rect = CGRect(x: x, y: y, width: 7, height: 11)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2),
                                 with: .color(Color(hue: hue, saturation: 0.85, brightness: 1).opacity(0.9)))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
    private func fract(_ v: Double) -> Double { v - floor(v) }
}

private struct Marquee: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30.0)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let offset = -CGFloat((t * 55).truncatingRemainder(dividingBy: 320))
            GeometryReader { geo in
                Text(String(repeating: text, count: 4))
                    .font(.headline.weight(.black)).tracking(2)
                    .lineLimit(1).fixedSize()
                    .offset(x: offset)
                    .frame(width: geo.size.width, alignment: .leading)
                    .clipped()
                    .opacity(0.85)
            }
            .frame(height: 24)
        }
        .accessibilityHidden(true)
    }
}

private struct VinylArtwork: View {
    let url: URL?
    let track: Track?
    let spinning: Bool
    var diameter: CGFloat = 284
    var body: some View {
        TimelineView(.animation(minimumInterval: spinning ? 1.0 / 30.0 : 1)) { timeline in
            let angle = spinning ? timeline.date.timeIntervalSinceReferenceDate * 28 : 0
            ZStack {
                Circle().fill(.black).frame(width: diameter, height: diameter)
                ForEach([0.92, 0.82, 0.71], id: \.self) { f in
                    let d = diameter * f
                    Circle().stroke(.white.opacity(0.14), lineWidth: 1).frame(width: d, height: d)
                }
                Artwork(url: url, side: diameter * 0.59, isCircle: true, track: track)
                Circle().fill(.white).frame(width: 20, height: 20)
                Circle().fill(.black).frame(width: 7, height: 7)
            }
            .rotationEffect(.degrees(angle.truncatingRemainder(dividingBy: 360)))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 18)
        }
    }
}

private struct EqualizerBars: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(.white)
                        .frame(width: 3, height: 5 + 8 * abs(sin(t * 5 + Double(i) * 1.3)))
                }
            }
            .frame(height: 14)
        }
        .accessibilityHidden(true)
    }
}

private struct StorySlide<Content: View>: View {
    var alignment: HorizontalAlignment = .center
    var spacing: CGFloat = 18
    var scrollable = false
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    var body: some View {
        Group {
            if scrollable {
                // Finale/empty can exceed small screens: scroll, never clip.
                GeometryReader { geo in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: alignment, spacing: spacing) { content }
                            .frame(maxWidth: .infinity, minHeight: geo.size.height,
                                   alignment: alignment == .center ? .center : .leading)
                    }
                }
            } else {
                VStack(alignment: alignment, spacing: spacing) { content }
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: alignment == .center ? .center : .leading)
            }
        }
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.9)
            .offset(y: shown || reduceMotion ? 0 : 44)
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.24)) { shown = true }
            }
    }
}

private struct CountUp: View {
    let value: Int
    var size: CGFloat = 92
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0
    var body: some View {
        Text(shown.formatted())
            .font(.system(size: size, weight: .black, design: .rounded))
            .minimumScaleFactor(0.5).lineLimit(1)
            .contentTransition(.numericText(value: Double(shown)))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            .task {
                guard value > 0, !reduceMotion else { shown = value; return }
                for step in 1...46 {
                    if Task.isCancelled { return }
                    let f = Double(step) / 46
                    withAnimation(.easeOut(duration: 0.05)) {
                        shown = Int((Double(value) * (1 - pow(1 - f, 3))).rounded())
                    }
                    try? await Task.sleep(for: .milliseconds(30))
                }
                shown = value
            }
            .accessibilityLabel(value.formatted())
    }
}
