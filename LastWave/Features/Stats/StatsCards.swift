import Charts
import SwiftUI

/// Tiles side by side, or one below the other when text is very large.
struct StatTiles<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout { content }.fixedSize(horizontal: false, vertical: true)
    }
}

struct StatTile: View {
    let value: String
    let label: String
    let detail: String?

    init(_ value: String, label: String, detail: String? = nil) {
        self.value = value
        self.label = label
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).waveFont(.number).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).waveFont(.label).foregroundStyle(Color.waveSecondary)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Color.waveSecondary) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .waveCard(padding: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue([value, detail].compactMap(\.self).joined(separator: ", "))
    }
}

struct HeroCard: View {
    let stats: ListeningStats
    let isComplete: Bool

    var body: some View {
        let total = stats.total
        let plays = counted(total.plays, "play")
        VStack(alignment: .leading, spacing: 4) {
            Text(stats.range.periodTitle).waveFont(.section).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                if !isComplete || (total.hasTime && total.playsWithoutLength > 0) { Text("At least").waveFont(.label) }
                Text(total.hasTime ? listeningTime(total.time) : total.plays.formatted())
                    .waveFont(.hero)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel(total.hasTime ? "\(listeningTime(total.time, isSpoken: true)) of listening" : plays)
                if total.hasTime {
                    Text(isComplete ? plays : "At least \(plays)").waveFont(.button)
                } else {
                    Text(total.plays == 1 ? "play" : "plays").waveFont(.button).accessibilityHidden(true)
                }
            }
            .padding(.top, 12)
            // Without all plays the period before is cut short, and the comparison would be wrong.
            if isComplete, let change = stats.changeText {
                Label(change, systemImage: (stats.change ?? 0) < 0 ? "arrow.down.right" : "arrow.up.right")
                    .font(.subheadline)
                    .padding(.top, 8)
            }
            if total.hasTime, total.playsWithoutLength > 0 {
                Text("\(counted(total.playsWithoutLength, "play")) without a known length \(total.playsWithoutLength == 1 ? "is" : "are") not in the time.")
                    .font(.footnote)
                    .padding(.top, 8)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // The colours of the most played cover. Weak enough to keep all text on it above 4.5:1.
            Color.waveCard.overlay(alignment: .trailing) {
                if let cover = stats.top[.songs]?.first?.artworkURL {
                    Artwork(url: cover, side: Metrics.detailArtwork).blur(radius: 48).opacity(0.35)
                }
            }
        }
        .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

struct TimelineCard: View {
    private enum Metric: CaseIterable { case plays, time }

    let stats: ListeningStats

    @Environment(\.dynamicTypeSize) private var size
    @State private var metric = Metric.plays
    @State private var selectedDate: Date?

    /// A source that stops giving lengths takes the choice away.
    private var shownMetric: Metric { stats.total.hasTime ? metric : .plays }
    private var selected: ListeningStats.Bar? {
        selectedDate.flatMap { date in stats.timeline.last { $0.start <= date } } ?? stats.timeline.max { value($0) < value($1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                WaveSectionTitle("Timeline").frame(maxWidth: .infinity, alignment: .leading)
                if stats.total.hasTime {
                    WaveSegments(options: Metric.allCases, selection: $metric) { $0 == .plays ? "Plays" : "Time" }
                        .frame(maxWidth: size.isAccessibilitySize ? .infinity : 160)
                }
            }
            if let selected {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text(selected)).waveFont(.number)
                    Text(stats.range.barTitle(selected.start)).font(.footnote).foregroundStyle(Color.waveSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            chart
        }
        .waveCard()
        .sensoryFeedback(.selection, trigger: selectedDate) { _, new in new != nil }
        .onChange(of: [stats.timeline.first?.start, stats.timeline.last?.start]) { selectedDate = nil }
    }

    private var chart: some View {
        Chart(stats.timeline) { bar in
            BarMark(x: .value("Time", bar.start, unit: stats.range.barUnit), y: .value("Amount", value(bar)))
                .cornerRadius(4)
                // Mixed, not see-through: the grid runs behind the bars.
                .foregroundStyle(bar.start == selected?.start ? Color.waveAccent : Color.waveAccent.blended(with: .waveCard, by: 0.55))
                .accessibilityLabel(stats.range.barTitle(bar.start))
                .accessibilityValue(text(bar, isSpoken: true))
        }
        .chartXAxis {
            AxisMarks(values: labelledDates) { _ in
                AxisValueLabel(format: axisFormat, anchor: stats.range == .today ? .topLeading : .top)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                // Half a play means nothing.
                if let value = mark.as(Double.self), shownMetric == .time || value == value.rounded() {
                    AxisGridLine()
                    AxisValueLabel { Text(shownMetric == .plays ? value.formatted() : listeningTime(value * timeUnit)) }
                }
            }
        }
        .chartYScale(domain: 0...(stats.timeline.map(value).max() ?? 1))
        .chartXSelection(value: $selectedDate)
        // The system's own gesture needs a hold and forgets the bar on release.
        .chartGesture { chart in
            SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) }
        }
        .frame(height: 200)
    }

    /// Whole hours or minutes, so that the axis gets round steps.
    private var timeUnit: Double { stats.timeline.contains { $0.totals.time >= 7_200 } ? 3_600 : 60 }

    private func value(_ bar: ListeningStats.Bar) -> Double {
        shownMetric == .plays ? Double(bar.totals.plays) : bar.totals.time / timeUnit
    }

    private func text(_ bar: ListeningStats.Bar, isSpoken: Bool = false) -> String {
        shownMetric == .plays ? counted(bar.totals.plays, "play") : listeningTime(bar.totals.time, isSpoken: isSpoken)
    }

    /// Where labels go: under the middle of a bar, or from its start for hours, which are wider. None in the last days of a month, where it would not fit.
    private var labelledDates: [Date] {
        let step = switch stats.range {
        case .today: size.isAccessibilitySize ? 12 : 6
        case .month: 7
        case .week, .year: 1
        }
        let half: TimeInterval = switch stats.range {
        case .today: 0
        case .week, .month: 43_200
        case .year: 15 * 86_400
        }
        return stride(from: 0, to: min(28, stats.timeline.count), by: step).map { stats.timeline[$0].start.addingTimeInterval(half) }
    }

    private var axisFormat: Date.FormatStyle {
        switch stats.range {
        case .today: .dateTime.hour()
        case .week: size.isAccessibilitySize ? .dateTime.weekday(.narrow) : .dateTime.weekday(.abbreviated)
        case .month: .dateTime.day()
        case .year: .dateTime.month(.narrow)
        }
    }
}

struct HoursCard: View {
    private static let height: CGFloat = 96

    let stats: ListeningStats

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if let busiest = stats.busiestHour {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    WaveSectionTitle("By Hour")
                    Text("You listen most around \(hourName(busiest)).").font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                HStack(alignment: .bottom, spacing: Metrics.connectedGap) {
                    ForEach(stats.hours.indices, id: \.self) { hour in
                        let share = CGFloat(stats.hours[hour]) / CGFloat(stats.hours[busiest])
                        Capsule()
                            .fill(Color.waveAccent.opacity(hour == busiest ? 1 : 0.45))
                            .frame(maxWidth: 16)
                            .frame(height: max(6, Self.height * share))
                            .frame(maxWidth: .infinity)
                            .accessibilityElement()
                            .accessibilityLabel(hourName(hour))
                            .accessibilityValue(counted(stats.hours[hour], "play"))
                    }
                }
                .frame(height: Self.height, alignment: .bottom)
                HStack(spacing: 0) {
                    ForEach(size.isAccessibilitySize ? [0, 12] : [0, 6, 12, 18], id: \.self) { hour in
                        Text(hourName(hour, minutes: false))
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .foregroundStyle(Color.waveSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .accessibilityHidden(true)
            }
            .waveCard()
        }
    }
}

struct RecordsSection: View {
    let stats: ListeningStats

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Records")
            // A single day has no best day and no average.
            if stats.range != .today, let best = stats.bestDay {
                StatTiles {
                    StatTile(
                        counted(best.totals.plays, "play"), label: "Best Day",
                        detail: best.start.formatted(.dateTime.day().month(.abbreviated).weekday(.abbreviated))
                    )
                    StatTile(average, label: "Average per Active Day")
                }
            }
            StatTiles {
                StatTile(text(stats.longestStreak), label: "Longest Streak")
                StatTile(text(stats.currentStreak), label: "Current Streak")
            }
        }
    }

    private var average: String {
        let days = max(1, stats.activeDays)
        return stats.total.hasTime && stats.total.playsWithoutLength == 0
            ? listeningTime(stats.total.time / Double(days))
            : counted(Int((Double(stats.total.plays) / Double(days)).rounded()), "play")
    }

    private func text(_ streak: ListeningStats.Streak) -> String {
        streak.days > 0 && streak.isCut ? "\(streak.days.formatted())+ days" : counted(streak.days, "day")
    }
}

struct TopSection: View {
    let stats: ListeningStats

    @Environment(AppServices.self) private var services
    @State private var kind = ListeningStats.TopKind.songs

    var body: some View {
        let items = stats.top[kind] ?? []
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("On Repeat")
            WaveSegments(options: ListeningStats.TopKind.allCases, selection: $kind) {
                switch $0 {
                case .songs: "Songs"
                case .artists: "Artists"
                case .albums: "Albums"
                }
            }
            if items.isEmpty {
                Text("These plays don't name any \(kind == .albums ? "albums" : "artists").").font(.subheadline).foregroundStyle(Color.waveSecondary).waveCard()
            }
            VStack(spacing: Metrics.connectedGap) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Group {
                        if let track = item.track {
                            Button { play(track, in: items) } label: { row(item, rank: index + 1, most: items[0].plays) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Plays the song")
                        } else {
                            row(item, rank: index + 1, most: items[0].plays)
                        }
                    }
                    .connectedRow(index: index, count: items.count)
                }
            }
        }
    }

    private func row(_ item: ListeningStats.TopItem, rank: Int, most: Int) -> some View {
        TopRow(item: item, rank: rank, share: Double(item.plays) / Double(most), isArtist: kind == .artists)
    }

    private func play(_ track: Track, in items: [ListeningStats.TopItem]) {
        let tracks = items.compactMap(\.track)
        services.player.play(tracks, startingAt: tracks.firstIndex { $0.id == track.id } ?? 0)
    }
}

private struct TopRow: View {
    let item: ListeningStats.TopItem
    let rank: Int
    /// Of the plays of the first row.
    let share: Double
    let isArtist: Bool

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 12) {
            Text(rank.formatted())
                .waveFont(.label)
                .fixedSize()
                .frame(minWidth: 20)
            Artwork(url: item.artworkURL, side: Metrics.rowArtwork, isCircle: isArtist)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body).lineLimit(size.isAccessibilitySize ? 3 : 1)
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if let subtitle = item.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .lineLimit(size.isAccessibilitySize ? 3 : 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text(counted(item.plays, "play")).waveFont(.label).fixedSize()
                }
                .foregroundStyle(Color.waveSecondary)
                Capsule()
                    .fill(Color.waveControl)
                    .overlay {
                        GeometryReader { Capsule().fill(Color.waveAccent).frame(width: max(4, $0.size.width * share)) }
                    }
                    .frame(height: 4)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["\(rank)", item.title, item.subtitle].compactMap(\.self).joined(separator: ", "))
        .accessibilityValue(counted(item.plays, "play"))
    }
}
