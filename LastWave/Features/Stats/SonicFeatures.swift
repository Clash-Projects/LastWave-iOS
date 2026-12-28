import SwiftUI

// MARK: - Sonic Fingerprint

struct SonicFingerprintCard: View {
    let stats: ListeningStats
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: UIImage?

    private var seed: Int {
        stats.total.plays &* 31 &+ stats.songCount &* 7 &+ stats.currentStreak.days &* 131
            &+ (stats.top[.artists]?.first?.title.count ?? 0)
    }
    private var persona: String {
        stats.dayParts.max { $0.value < $1.value }?.key.listener ?? "Listener"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Sonic Fingerprint", systemImage: "waveform.path.ecg").waveFont(.section)
                Spacer()
                if let picture {
                    let image = Image(uiImage: picture)
                    ShareLink(item: image, preview: SharePreview("Sonic Fingerprint", image: image)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }.foregroundStyle(Color.waveAccent)
                }
            }
            organism
                .frame(height: 260)
                .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            Text("\(persona) · \(stats.artistCount) artists · \(stats.currentStreak.days)-day streak. Shaped by your top artists, listening hours and streak.")
                .font(.footnote).foregroundStyle(Color.secondary)
        }
        .waveCard()
        .task(id: seed) { draw() }
    }

    private var organism: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 3600 : 1.0 / 30.0)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(Gradient(colors: [.black, Color.waveAccent.opacity(0.35)]),
                                                   startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                // Living blob: radius modulated by daypart shares + streak.
                var blob = Path()
                let points = 72
                for i in 0...points {
                    let angle = Double(i) / Double(points) * 2 * .pi
                    let part = ListeningStats.DayPart.allCases[i % 4]
                    let share = stats.dayParts[part] ?? 0.1
                    let wobble = 1 + 0.18 * sin(angle * 3 + t * 0.9 + Double(seed % 17))
                    let radius = (58 + share * 130 + Double(min(stats.currentStreak.days, 30))) * wobble
                    let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius * 0.78)
                    if i == 0 { blob.move(to: point) } else { blob.addLine(to: point) }
                }
                blob.closeSubpath()
                context.fill(blob, with: .linearGradient(Gradient(colors: [Color.waveAccent, Color.waveAccent.opacity(0.35)]),
                                                         startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                context.stroke(blob, with: .color(.white.opacity(0.5)), lineWidth: 1.5)
                // Particles: one per top artist/song, orbiting.
                let items = (stats.top[.artists] ?? []) + (stats.top[.songs] ?? [])
                for (index, item) in items.prefix(18).enumerated() {
                    let angle = t * (0.15 + Double(index % 5) * 0.05) + Double(index) * 2.4
                    let orbit = 70.0 + Double((index * 37 + seed) % 90)
                    let point = CGPoint(x: center.x + cos(angle) * orbit, y: center.y + sin(angle) * orbit * 0.72)
                    let radius = 2.0 + min(Double(item.plays), 20) / 4
                    context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                                 with: .color(.white.opacity(0.85)))
                }
            }
        }
    }

    private func draw() {
        let renderer = ImageRenderer(content: organism.frame(width: 360, height: 260))
        renderer.scale = 3
        picture = renderer.uiImage
    }
}

// MARK: - Time Machine

struct TimeMachineCard: View {
    @Environment(AppServices.self) private var services
    @State private var selected: Date?

    private var months: [Date] {
        let calendar = Calendar.current
        let starts = Set(services.library.history.map { calendar.dateInterval(of: .month, for: $0.playedAt)?.start ?? calendar.startOfDay(for: $0.playedAt) })
        return starts.sorted(by: >)
    }
    private func entries(in month: Date) -> [HistoryEntry] {
        let calendar = Calendar.current
        return services.library.history.filter { calendar.isDate($0.playedAt, equalTo: month, toGranularity: .month) }
    }
    private func topTracks(in month: Date) -> [Track] {
        var counts: [String: (Track, Int)] = [:]
        for entry in entries(in: month) { counts[entry.track.id, default: (entry.track, 0)].1 += 1 }
        return counts.values.sorted { $0.1 > $1.1 }.prefix(20).map(\.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Time Machine", systemImage: "clock.arrow.circlepath").waveFont(.section)
            if months.isEmpty {
                Text("Play some songs and your months will appear here to re-live.").font(.footnote).foregroundStyle(Color.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(months, id: \.self) { month in
                            Button(month.formatted(.dateTime.month(.abbreviated).year())) { selected = month }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background((selected ?? months.first) == month ? Color.waveAccent : Color.waveControl, in: .capsule)
                                .foregroundStyle((selected ?? months.first) == month ? Color.waveOnAccent : Color.primary)
                        }
                    }
                }
                if let month = selected ?? months.first {
                    let periodEntries = entries(in: month)
                    let tracks = topTracks(in: month)
                    Text("\(month.formatted(.dateTime.month(.wide).year())) · \(periodEntries.count) plays · \(Set(periodEntries.map(\.track.primaryArtist)).count) artists")
                        .font(.subheadline.weight(.semibold))
                    ForEach(Array(tracks.prefix(5).enumerated()), id: \.element.id) { index, track in
                        HStack(spacing: 10) {
                            Text("\(index + 1)").font(.headline).foregroundStyle(Color.waveAccent).frame(width: 22)
                            Artwork(url: track.artworkURL, side: 40, track: track)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title).lineLimit(1)
                                Text(track.artistLine).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    Button {
                        services.player.play(tracks, startingAt: 0)
                    } label: {
                        Label("Play \(month.formatted(.dateTime.month(.wide)))", systemImage: "play.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Color.waveAccent, in: .capsule).foregroundStyle(Color.waveOnAccent)
                    }.disabled(tracks.isEmpty)
                }
            }
        }
        .waveCard()
    }
}

// MARK: - Song DNA (estimated from metadata + your history, not audio analysis)

struct SongDNA: Equatable {
    var energy, danceability, mood, tempo: Double // 0...1, estimated

    init(track: Track, plays: Int, hour: Int?) {
        var hash = 5381
        for scalar in (track.title + track.primaryArtist).unicodeScalars { hash = (hash &* 33) &+ Int(scalar.value) }
        func unit(_ salt: Int) -> Double { Double(abs((hash &+ salt &* 2654435761) % 1000)) / 1000 }
        let durationFactor = min(max((track.duration ?? 210) / 360, 0.3), 1)
        let playFactor = min(Double(plays) / 20, 1)
        let nightFactor = (hour.map { $0 >= 22 || $0 < 5 } ?? false) ? 0.15 : 0.0
        energy = min(1, 0.25 + unit(1) * 0.55 + playFactor * 0.2)
        danceability = min(1, 0.2 + unit(2) * 0.6 + (1 - durationFactor) * 0.2)
        mood = min(1, max(0, 0.3 + unit(3) * 0.55 - nightFactor))
        tempo = min(1, 0.25 + unit(4) * 0.5 + (1 - durationFactor) * 0.25)
    }

    func distance(to other: SongDNA) -> Double {
        sqrt(pow(energy - other.energy, 2) + pow(danceability - other.danceability, 2)
             + pow(mood - other.mood, 2) + pow(tempo - other.tempo, 2))
    }
}

struct SongDNAView: View {
    let track: Track
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss

    private var plays: Int { services.library.history.filter { $0.track.id == track.id }.count }
    private var dna: SongDNA { SongDNA(track: track, plays: plays, hour: Calendar.current.component(.hour, from: .now)) }
    private var twins: [(Track, Double)] {
        var seen = Set<String>()
        let pool = (services.library.history.map(\.track) + services.library.liked)
            .filter { $0.id != track.id && seen.insert($0.id).inserted }
        return pool.map { ($0, dna.distance(to: SongDNA(track: $0, plays: 0, hour: nil))) }
            .sorted { $0.1 < $1.1 }.prefix(6).map { ($0.0, max(0, 1 - $0.1 / 2)) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Artwork(url: track.artworkURL, side: 64, track: track)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).waveFont(.section).lineLimit(2)
                            Text(track.artistLine).foregroundStyle(Color.secondary).lineLimit(1)
                        }
                    }
                    genome("Energy", dna.energy)
                    genome("Danceability", dna.danceability)
                    genome("Mood", dna.mood)
                    genome("Tempo", dna.tempo)
                    Text("Estimated from track metadata and your play history — not audio analysis.")
                        .font(.caption).foregroundStyle(Color.secondary)
                    if !twins.isEmpty {
                        Text("DNA Twins").waveFont(.section)
                        ForEach(twins, id: \.0.id) { twin, match in
                            Button { services.player.play([twin], startingAt: 0) } label: {
                                HStack(spacing: 10) {
                                    Artwork(url: twin.artworkURL, side: 44, track: twin)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(twin.title).foregroundStyle(Color.primary).lineLimit(1)
                                        Text(twin.artistLine).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Text("\(Int(match * 100))%").font(.headline).foregroundStyle(Color.waveAccent)
                                    Image(systemName: "play.fill").foregroundStyle(Color.waveAccent)
                                }.waveCard(padding: 10)
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(Metrics.margin)
            }
            .navigationTitle("Song DNA")
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func genome(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(label).font(.subheadline.weight(.semibold)); Spacer(); Text("\(Int(value * 100))").foregroundStyle(Color.secondary) }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.waveControl)
                    Capsule().fill(LinearGradient(colors: [Color.waveAccent.opacity(0.5), Color.waveAccent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * value)
                }
            }.frame(height: 12)
        }
    }
}
