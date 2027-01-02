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

/// A number that rolls up from zero, and on to the next one when it changes.
private struct RollingText: View {
    let value: Double
    let text: (Double) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0

    var body: some View {
        Text(text(shown))
            .contentTransition(.numericText(value: shown))
            .onChange(of: value, initial: true) { withAnimation(reduceMotion ? nil : .smooth(duration: 1)) { shown = value } }
    }
}

struct HeroCard: View {
    let stats: ListeningStats
    let isComplete: Bool
    let poster: [Color]

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let total = stats.total
        let plays = counted(total.plays, "play")
        let covers = (stats.top[.songs] ?? []).compactMap(\.artworkURL)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(stats.range.periodTitle).waveFont(.section).accessibilityAddTraits(.isHeader)
                    if !isComplete || (total.hasTime && total.playsWithoutLength > 0) { Text("At least").waveFont(.label) }
                }
                Spacer(minLength: 12)
                if !size.isAccessibilitySize { CoverPile(urls: Array(covers.prefix(4))) }
            }
            VStack(alignment: .leading, spacing: 0) {
                RollingText(value: total.hasTime ? total.time : Double(total.plays)) { [hasTime = total.hasTime] in
                    hasTime ? listeningTime($0) : Int($0).formatted()
                }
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
            .padding(.top, 20)
            // Without all plays the period before is cut short, and the comparison would be wrong.
            if isComplete, let change = stats.changeText {
                Label(change, systemImage: (stats.change ?? 0) < 0 ? "arrow.down.right" : "arrow.up.right")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.14), in: .rect(cornerRadius: 16, style: .continuous))
                    .padding(.top, 12)
            }
            if let topSong = stats.top[.songs]?.first {
                HStack(spacing: 12) {
                    Artwork(url: topSong.artworkURL, side: 52, track: topSong.track)
                        .clipShape(.rect(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Top Song").font(.caption.weight(.semibold)).foregroundStyle(Color.waveSecondary)
                        Text(topSong.title).font(.headline).lineLimit(1)
                        Text("\(topSong.subtitle ?? "") · \(counted(topSong.plays, "play"))").font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(.white.opacity(0.10), in: .rect(cornerRadius: 12, style: .continuous))
                .padding(.top, 16)
            }
            if total.hasTime, total.playsWithoutLength > 0 {
                Text("\(counted(total.playsWithoutLength, "play")) without a known length \(total.playsWithoutLength == 1 ? "is" : "are") not in the time.")
                    .font(.footnote)
                    .padding(.top, 8)
            }
        }
        .foregroundStyle(Color.primary)
        .padding(20)
        .posterCard(poster)
    }
}

/// Covers that lie on each other like a hand of cards.
private struct CoverPile: View {
    let urls: [URL]

    var body: some View {
        HStack(spacing: -22) {
            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                Artwork(url: url, side: 52)
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                    .rotationEffect(.degrees(index.isMultiple(of: 2) ? -4 : 5))
                    .zIndex(Double(-index))
            }
        }
        .accessibilityHidden(true)
    }
}

struct TimelineCard: View {
    private enum Metric: CaseIterable { case plays, time }

    let stats: ListeningStats
    let tint: Color

    @Environment(\.dynamicTypeSize) private var size
    @State private var metric = Metric.plays
    @State private var selectedDate: Date?
    @State private var hasGrown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            BarMark(x: .value("Time", bar.start, unit: stats.range.barUnit), y: .value("Amount", hasGrown ? value(bar) : 0))
                .cornerRadius(4)
                // Mixed, not see-through: the grid runs behind the bars.
                .foregroundStyle(bar.start == selected?.start ? tint : tint.blended(with: .waveCard, by: 0.55))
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
        .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 0.8, bounce: 0.2)) { hasGrown = true } }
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

/// A day as a clock with 24 hours, midnight on top: the longer a ray, the more plays.
struct ClockCard: View {
    let stats: ListeningStats
    let tint: Color

    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var growth = 0.0

    var body: some View {
        if let busiest = stats.busiestHour {
            let parts = stats.dayParts
            let main = ListeningStats.DayPart.allCases.max { parts[$0, default: 0] < parts[$1, default: 0] } ?? .evening
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    WaveSectionTitle(main.listener)
                    Text("You listen most around \(hourName(busiest)).").font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                clock(busiest: busiest).accessibilityHidden(true)
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    ForEach(ListeningStats.DayPart.allCases, id: \.self) { part in
                        VStack(spacing: 4) {
                            Image(systemName: part.symbol)
                                .font(.body)
                                .foregroundStyle(part == main ? tint : Color.waveSecondary)
                                .frame(height: 24)
                                .accessibilityHidden(true)
                            Text(parts[part, default: 0], format: .percent.precision(.fractionLength(0))).waveFont(.button)
                            Text(part.title).font(.caption).foregroundStyle(Color.waveSecondary).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .waveCard()
            .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 1, bounce: 0.25)) { growth = 1 } }
        }
    }

    private func clock(busiest: Int) -> some View {
        let shares = stats.hours.map { Double($0) / Double(max(1, stats.hours[busiest])) }
        let stroke = StrokeStyle(lineWidth: 9, lineCap: .round)
        return ZStack {
            ClockRays(shares: Array(repeating: 1, count: 24), growth: 1).stroke(Color.waveControl, style: stroke)
            ClockRays(shares: shares, growth: growth).stroke(tint.blended(with: .waveCard, by: 0.4), style: stroke)
            ClockRays(shares: shares.enumerated().map { $0.offset == busiest ? $0.element : 0 }, growth: growth).stroke(tint, style: stroke)
            VStack(spacing: 0) {
                Text(hourName(busiest, minutes: false)).waveFont(.number)
                Text(counted(stats.hours[busiest], "play")).font(.footnote).foregroundStyle(Color.waveSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: 84)
        }
        .frame(width: 212, height: 212)
        .padding(.horizontal, 40)
        .padding(.vertical, 22)
        .overlay(alignment: .top) { label(0) }
        .overlay(alignment: .trailing) { label(6) }
        .overlay(alignment: .bottom) { label(12) }
        .overlay(alignment: .leading) { label(18) }
        .frame(maxWidth: .infinity)
    }

    private func label(_ hour: Int) -> some View {
        Text(hourName(hour, minutes: false)).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.waveSecondary).fixedSize()
    }
}

/// One ray for each hour, from the middle outwards; hours with a share of 0 have none.
private struct ClockRays: Shape {
    let shares: [Double]
    var growth: Double

    var animatableData: Double {
        get { growth }
        set { growth = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let (outer, inner) = (rect.width / 2 - 5, rect.width * 0.25)
        for (hour, share) in shares.enumerated() where share > 0 {
            let angle = Double(hour) / Double(shares.count) * 2 * .pi - .pi / 2
            let end = inner + (outer - inner) * max(0, share * growth)
            path.move(to: CGPoint(x: rect.midX + cos(angle) * inner, y: rect.midY + sin(angle) * inner))
            path.addLine(to: CGPoint(x: rect.midX + cos(angle) * end, y: rect.midY + sin(angle) * end))
        }
        return path
    }
}

/// The current streak, the longest one, and every day of the period.
struct StreakCard: View {
    let stats: ListeningStats
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(stats.currentStreak.days > 0 ? tint : Color.waveSecondary)
                    .frame(width: 56, height: 56)
                    .background(Color.waveControl, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(text(stats.currentStreak)).waveFont(.title)
                    Text("Current streak").font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(text(stats.longestStreak)).waveFont(.button)
                    Text("Longest").font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if !stats.days.isEmpty {
                DayGrid(days: stats.days, isYear: stats.range == .year, tint: tint)
                    .accessibilityElement()
                    .accessibilityLabel("Active days")
                    .accessibilityValue("\(stats.activeDays) of \(stats.days.count(where: { $0.start <= .now }))")
            }
        }
        .waveCard()
    }

    private func text(_ streak: ListeningStats.Streak) -> String {
        streak.days > 0 && streak.isCut ? "\(streak.days.formatted())+ days" : counted(streak.days, "day")
    }
}

/// One cell for each day: weeks as rows, or as columns for a year. The fuller a cell, the more plays.
private struct DayGrid: View {
    let days: [ListeningStats.Bar]
    let isYear: Bool
    let tint: Color

    var body: some View {
        let calendar = Calendar.current
        // Empty places before the first day, so that a weekday keeps its row or column.
        let offset = days.first.map { (calendar.component(.weekday, from: $0.start) - calendar.firstWeekday + 7) % 7 } ?? 0
        let weeks = (offset + days.count + 6) / 7
        let most = Double(days.map(\.totals.plays).max() ?? 0)
        let columns = isYear ? weeks : 7
        VStack(spacing: 6) {
            if !isYear {
                HStack(spacing: 0) {
                    ForEach(0..<7) { day in
                        Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + day) % 7])
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.waveSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            Canvas { context, size in
                let gap: CGFloat = isYear ? 1.5 : 5
                let width = (size.width + gap) / CGFloat(columns)
                let height = (size.height + gap) / CGFloat(isYear ? 7 : weeks)
                for (index, day) in days.enumerated() {
                    let place = offset + index
                    let (column, row) = isYear ? (place / 7, place % 7) : (place % 7, place / 7)
                    let cell = CGRect(x: CGFloat(column) * width, y: CGFloat(row) * height, width: width - gap, height: height - gap)
                    let shape = Path(roundedRect: cell, cornerRadius: min(9, cell.height * 0.32), style: .continuous)
                    if day.totals.plays > 0 {
                        context.fill(shape, with: .color(tint.opacity(0.3 + 0.7 * Double(day.totals.plays) / most)))
                    } else {
                        context.fill(shape, with: .color(.waveControl.opacity(day.start <= .now ? 1 : 0.5)))
                    }
                }
            }
            .aspectRatio(isYear ? CGFloat(columns) / 7 : 7 * 1.45 / CGFloat(weeks), contentMode: .fit)
        }
        .frame(maxWidth: isYear ? .infinity : 420)
        .frame(maxWidth: .infinity)
    }
}

struct RecordsSection: View {
    let stats: ListeningStats

    var body: some View {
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
    }

    private var average: String {
        let days = max(1, stats.activeDays)
        return stats.total.hasTime && stats.total.playsWithoutLength == 0
            ? listeningTime(stats.total.time / Double(days))
            : counted(Int((Double(stats.total.plays) / Double(days)).rounded()), "play")
    }
}

struct TopSection: View {
    let stats: ListeningStats
    let tint: Color

    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var size
    @State private var kind = ListeningStats.TopKind.songs

    var body: some View {
        let items = stats.top[kind] ?? []
        let winners = 0
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Top \(kind == .songs ? "Songs" : kind == .artists ? "Artists" : "Albums")")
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
            if winners > 0 {
                Podium(items: Array(items.prefix(winners)), isArtists: kind == .artists, tint: tint) { play($0, in: items) }.id(kind)
            }
            VStack(spacing: Metrics.connectedGap) {
                ForEach(Array(items.enumerated().dropFirst(winners)), id: \.element.id) { index, item in
                    Group {
                        if let track = item.track {
                            Button { play(track, in: items) } label: { row(item, rank: index + 1, most: items[0].plays) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Plays the song")
                        } else {
                            row(item, rank: index + 1, most: items[0].plays)
                        }
                    }
                    .connectedRow(index: index - winners, count: items.count - winners)
                }
            }
        }
    }

    private func row(_ item: ListeningStats.TopItem, rank: Int, most: Int) -> some View {
        TopRow(item: item, rank: rank, share: Double(item.plays) / Double(most), isArtist: kind == .artists, tint: tint)
    }

    private func play(_ track: Track, in items: [ListeningStats.TopItem]) {
        let tracks = items.compactMap(\.track)
        services.player.play(tracks, startingAt: tracks.firstIndex { $0.id == track.id } ?? 0)
    }
}

/// The first three on their steps: second, first, third.
private struct Podium: View {
    let items: [ListeningStats.TopItem]
    let isArtists: Bool
    let tint: Color
    let play: (Track) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasRisen = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            place(1, cover: 82, step: 62)
            place(0, cover: 106, step: 96)
            place(2, cover: 82, step: 42)
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.3)) { hasRisen = true } }
    }

    @ViewBuilder
    private func place(_ index: Int, cover: CGFloat, step: CGFloat) -> some View {
        let item = items[index]
        if let track = item.track {
            Button { play(track) } label: { column(item, index: index, cover: cover, step: step) }
                .buttonStyle(WaveCardStyle())
                .accessibilityHint("Plays the song")
        } else {
            column(item, index: index, cover: cover, step: step)
        }
    }

    private func column(_ item: ListeningStats.TopItem, index: Int, cover: CGFloat, step: CGFloat) -> some View {
        VStack(spacing: 8) {
            Artwork(url: item.artworkURL, side: cover, isCircle: isArtists, track: item.track)
                .shadow(color: .black.opacity(index == 0 ? 0.25 : 0), radius: 12, y: 6)
            VStack(spacing: 1) {
                Text(item.title).font(.subheadline.weight(.semibold))
                Text(counted(item.plays, "play")).font(.caption).foregroundStyle(Color.waveSecondary)
            }
            .lineLimit(1)
            Text((index + 1).formatted())
                .waveFont(index == 0 ? .display : .title)
                .foregroundStyle(index == 0 ? Color.waveOnAccent : Color.primary)
                .padding(.top, 6)
                .frame(maxWidth: .infinity, minHeight: 40, maxHeight: .infinity, alignment: .top)
                .frame(height: hasRisen ? step : 40)
                .background(index == 0 ? tint : Color.waveControl, in: .rect(cornerRadius: 18, style: .continuous))
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["\(index + 1)", item.title, item.subtitle].compactMap(\.self).joined(separator: ", "))
        .accessibilityValue(counted(item.plays, "play"))
        .accessibilitySortPriority(Double(-index))
    }
}

private struct TopRow: View {
    let item: ListeningStats.TopItem
    let rank: Int
    /// Of the plays of the first row.
    let share: Double
    let isArtist: Bool
    let tint: Color

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 12) {
            Text(rank.formatted())
                .waveFont(.label)
                .fixedSize()
                .frame(minWidth: 20)
            Artwork(url: item.artworkURL, side: Metrics.rowArtwork, isCircle: isArtist, track: item.track)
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
                        GeometryReader { Capsule().fill(tint).frame(width: max(4, $0.size.width * share)) }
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
