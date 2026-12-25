import SwiftUI

extension View {
    /// A card in the deep colours of a cover, with LastWave's waves. Always dark, so its text is always white.
    func posterCard(_ colors: [Color], isMoving: Bool = false) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay { Waves(isMoving: isMoving) }
            }
            .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .environment(\.colorScheme, .dark)
    }
}

/// Lines like water that roll slowly while music plays.
private struct Waves: View {
    let isMoving: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isMoving || reduceMotion)) { timeline in
            Canvas { context, size in
                // The waves are back where they started after this time.
                let time = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5 * Double.pi)
                let (width, height) = (Double(size.width), Double(size.height))
                for line in 0..<5 {
                    let depth = Double(line)
                    let (middle, swing) = (height * (0.5 + depth * 0.09), height * (0.13 - depth * 0.012))
                    var path = Path()
                    for x in stride(from: -4, through: width + 4, by: 4) {
                        let angle: Double = x / width * 2.2 * Double.pi + depth * 0.55 + time * 0.4
                        let point = CGPoint(x: x, y: middle + sin(angle) * swing)
                        if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    context.stroke(path, with: .color(.white.opacity(0.12 - depth * 0.018)), lineWidth: 1.5)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Up to three covers held like cards, the first one in front. They open when they appear.
struct CoverFan: View {
    let tracks: [Track]
    var side: CGFloat = 136

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false

    var body: some View {
        ZStack {
            ForEach(Array(tracks.prefix(3).enumerated().reversed()), id: \.offset) { index, track in
                // 0 for the middle, then right, then left.
                let place: CGFloat = index == 0 ? 0 : index == 1 ? 1 : -1
                Artwork(track: track, side: side)
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                    .scaleEffect(index == 0 ? 1 : 0.8)
                    .rotationEffect(.degrees(isOpen ? place * 9 : 0))
                    .offset(x: isOpen ? place * side * 0.6 : 0, y: index == 0 ? 0 : side * 0.04)
            }
        }
        .frame(maxWidth: side * 2.2, minHeight: side * 1.06)
        .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.35).delay(0.15)) { isOpen = true } }
        .accessibilityHidden(true)
    }
}
