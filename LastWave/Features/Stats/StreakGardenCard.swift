import SwiftUI

/// Listening Streak Garden: a plant that grows with the current streak.
/// Seed -> sprout -> plant -> bloom -> tree; wilts when the streak lapses.
struct StreakGardenCard: View {
    let stats: ListeningStats
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var streak: Int { stats.currentStreak.days }
    private var playedToday: Bool {
        let today = Calendar.current.startOfDay(for: .now)
        return stats.days.contains { Calendar.current.isDate($0.start, inSameDayAs: today) && $0.totals.plays > 0 }
            || (stats.range == .today && stats.total.plays > 0)
    }
    private var wilted: Bool { streak == 0 && stats.activeDays > 0 }
    private var drooping: Bool { streak > 0 && !playedToday }
    private var stage: String {
        switch streak {
        case 0: wilted ? "Wilted" : "Seed"
        case 1...2: "Sprout"
        case 3...6: "Plant"
        case 7...13: "Bloom"
        default: "Tree"
        }
    }
    private var caption: String {
        if wilted { return "Your garden wilted — play a song today to revive it. Longest streak: \(stats.longestStreak.days) days." }
        if drooping { return "\(streak)-day streak, drooping — play today to keep it growing. Longest: \(stats.longestStreak.days) days." }
        return "\(streak)-day streak · \(stats.activeDays) active days · longest \(stats.longestStreak.days) days. One leaf per active day."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Streak Garden", systemImage: "leaf.fill").waveFont(.section)
                Spacer()
                Text(stage).font(.caption.weight(.bold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.waveAccent.opacity(0.18), in: .capsule)
                    .foregroundStyle(Color.waveAccent)
            }
            garden.frame(height: 240)
                .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            Text(caption).font(.footnote).foregroundStyle(Color.secondary)
        }
        .waveCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Streak Garden, \(stage). \(caption)")
    }

    private var garden: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 3600 : 1.0 / 30.0)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(Gradient(colors: [.black, Color.waveAccent.opacity(0.30)]),
                                                   startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                let ground = size.height - 34
                // Soil mound
                var soil = Path()
                soil.move(to: CGPoint(x: size.width * 0.22, y: ground + 16))
                soil.addQuadCurve(to: CGPoint(x: size.width * 0.78, y: ground + 16),
                                  control: CGPoint(x: size.width / 2, y: ground - 26))
                soil.closeSubpath()
                context.fill(soil, with: .color(.brown.opacity(0.55)))

                let growth = min(1.0, Double(streak) / 21.0)
                let height = 26 + growth * 150
                let lean = wilted ? 34.0 : (drooping ? 14.0 : sin(t * 0.8) * 5)
                let base = CGPoint(x: size.width / 2, y: ground)
                let top = CGPoint(x: base.x + lean, y: ground - height)
                let stemColor: Color = wilted ? .brown : .green

                if streak == 0 && !wilted {
                    // Seed
                    context.fill(Path(ellipseIn: CGRect(x: base.x - 9, y: ground - 12, width: 18, height: 13)),
                                 with: .color(Color.waveAccent))
                    return
                }
                // Stem (curved)
                var stem = Path()
                stem.move(to: base)
                stem.addQuadCurve(to: top, control: CGPoint(x: base.x + lean * 0.2, y: ground - height * 0.55))
                context.stroke(stem, with: .color(stemColor), style: StrokeStyle(lineWidth: 5 + growth * 5, lineCap: .round))
                // Branches for tree stage
                if streak >= 14 {
                    for side in [-1.0, 1.0] {
                        var branch = Path()
                        let start = CGPoint(x: base.x + lean * 0.55, y: ground - height * 0.62)
                        branch.move(to: start)
                        branch.addQuadCurve(to: CGPoint(x: start.x + side * 52, y: start.y - 34),
                                            control: CGPoint(x: start.x + side * 26, y: start.y - 6))
                        context.stroke(branch, with: .color(stemColor), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    }
                }
                // Leaves: one per active day (capped), deterministic placement
                let leaves = min(max(stats.activeDays, streak), 40)
                for i in 0..<leaves {
                    let frac = leaves <= 1 ? 1.0 : Double(i) / Double(leaves - 1)
                    let y = ground - 18 - frac * (height - 26)
                    let x = base.x + lean * frac + sin(Double(i) * 2.4 + t * 0.7) * (16 + frac * 30)
                    let leafSize = 9 + frac * 10
                    let droop = wilted ? 12.0 : (drooping ? 6.0 : 0.0)
                    var leaf = Path()
                    leaf.move(to: CGPoint(x: x, y: y))
                    leaf.addQuadCurve(to: CGPoint(x: x + leafSize, y: y - leafSize * 0.5 + droop),
                                      control: CGPoint(x: x + leafSize * 0.4, y: y - leafSize + droop))
                    leaf.addQuadCurve(to: CGPoint(x: x, y: y),
                                      control: CGPoint(x: x + leafSize * 0.2, y: y + droop))
                    let color: Color = wilted ? .brown.opacity(0.8) : Color.waveAccent.opacity(0.55 + frac * 0.45)
                    context.fill(leaf, with: .color(color))
                }
                // Bloom / canopy
                if streak >= 7 {
                    let petals = streak >= 14 ? 14 : 8
                    let radius: CGFloat = streak >= 14 ? 44 : 24
                    for i in 0..<petals {
                        let angle = Double(i) / Double(petals) * 2 * .pi + t * 0.15
                        let center = CGPoint(x: top.x + cos(angle) * radius * 0.72,
                                             y: top.y + sin(angle) * radius * 0.55)
                        context.fill(Path(ellipseIn: CGRect(x: center.x - 13, y: center.y - 13, width: 26, height: 26)),
                                     with: .color(wilted ? .brown : Color.waveAccent.opacity(0.75)))
                    }
                    context.fill(Path(ellipseIn: CGRect(x: top.x - 12, y: top.y - 12, width: 24, height: 24)),
                                 with: .color(.yellow.opacity(0.9)))
                } else if streak >= 1 {
                    // Sprout tip
                    context.fill(Path(ellipseIn: CGRect(x: top.x - 10, y: top.y - 14, width: 20, height: 20)),
                                 with: .color(wilted ? .brown : .green.opacity(0.9)))
                }
            }
        }
    }
}
