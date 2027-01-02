import SwiftUI

/// When in the week listening happens: weekday rows (Monday first) by hour columns.
struct ListeningHeatmapCard: View {
    let stats: ListeningStats

    private static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    var body: some View {
        let peak = stats.weekdayHours.flatMap { $0 }.max() ?? 0
        if peak > 0 {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    WaveSectionTitle("Listening Map")
                    Text(summary(peak: peak)).font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                grid(peak: peak)
                legend
            }
            .waveCard()
        }
    }

    private func summary(peak: Int) -> String {
        var best = (day: 0, hour: 0)
        for (day, row) in stats.weekdayHours.enumerated() {
            for (hour, plays) in row.enumerated() where plays > stats.weekdayHours[best.day][best.hour] {
                best = (day, hour)
            }
        }
        return "Busiest: \(Self.days[best.day]) around \(hourName(best.hour)), \(counted(peak, "play"))."
    }

    private func grid(peak: Int) -> some View {
        VStack(spacing: 3) {
            ForEach(0..<7, id: \.self) { day in
                HStack(spacing: 3) {
                    Text(Self.days[day])
                        .font(.caption2)
                        .foregroundStyle(Color.waveSecondary)
                        .frame(width: 30, alignment: .leading)
                    ForEach(0..<24, id: \.self) { hour in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(cellColor(plays: stats.weekdayHours[day][hour], peak: peak))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
            HStack(spacing: 3) {
                Spacer().frame(width: 30)
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(hourName(hour, minutes: false))
                        .font(.caption2)
                        .foregroundStyle(Color.waveSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Listening heatmap by weekday and hour. \(summary(peak: peak))")
    }

    private func cellColor(plays: Int, peak: Int) -> Color {
        guard plays > 0 else { return Color.waveControl.opacity(0.45) }
        // Square-root scale so quiet hours still show against one huge peak.
        let share = (Double(plays) / Double(peak)).squareRoot()
        return Color.waveAccent.opacity(0.18 + 0.82 * share)
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text("Less").font(.caption2).foregroundStyle(Color.waveSecondary)
            ForEach([0.18, 0.4, 0.65, 1.0], id: \.self) { opacity in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.waveAccent.opacity(opacity))
                    .frame(width: 14, height: 14)
            }
            Text("More").font(.caption2).foregroundStyle(Color.waveSecondary)
            Spacer()
        }
        .accessibilityHidden(true)
    }
}
