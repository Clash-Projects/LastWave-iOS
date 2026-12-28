import SwiftUI

extension PlayerControlling {
    var runningMix: MixStatus? { lastMix.flatMap { $0.isRunning ? $0 : nil } }
}

extension MixStatus {
    var name: String { isAutomatic ? "Automix" : "Crossfade" }
}

/// Dims and returns without hurry while two songs are mixed.
struct SlowPulse: ViewModifier {
    let isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if isOn, !reduceMotion {
            content.phaseAnimator([1, 0.6]) { view, strength in view.opacity(strength) } animation: { _ in .easeInOut(duration: 1.2) }
        } else {
            content
        }
    }
}

/// Opened from the badge below the seek bar.
struct MixSheet: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WaveScrollPage {
                if let mix = services.player.lastMix { MixDetail(mix: mix) }
                Button("Change How Songs Are Mixed") {
                    dismiss()
                    navigator.open(.mixing)
                }
                .secondaryAction()
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(services.player.lastMix?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Two lines that become one: how the tempos of both songs meet, and how one song hands over to the other.
struct MixDetail: View {
    let mix: MixStatus

    private var notes: MixNotes { mix.plan.notes }

    var body: some View {
        let course = MixCourse(mix.plan)
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !mix.isRunning)) { context in
            let now = mix.time(at: context.date).map { min(max($0, course.range.lowerBound), course.range.upperBound) }
            VStack(alignment: .leading, spacing: 12) {
                diagnostics
                SongRow(label: "Going out", track: mix.old, color: .mixOld, bpm: (now ?? 0) <= mix.plan.length ? course.oldBPM : nil)
                SongRow(label: "Coming in", track: mix.new, color: .mixNew, bpm: now.map { course.newTempo(at: $0) } ?? course.newBPM)
                if course.oldBPM != nil || course.newBPM != nil {
                    graph("Tempo", calculation: tempo, note: tempoNote) { TempoGraph(course: course, now: now).frame(height: 160) }
                }
                graph("Volume", calculation: length, note: ([course.oldBPM == nil && course.newBPM == nil ? tempoNote : nil, keyNote, bassNote] as [String?])
                    .compactMap(\.self).joined(separator: " ")) { VolumeGraph(course: course, now: now).frame(height: 96) }
            }
        }
    }

    /// Why this mix is what it is, in plain numbers.
    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 6) {
            WaveSectionTitle("Diagnostics")
            Text(outcomeLine).font(.subheadline.weight(.semibold))
            if let confidence = confidenceLine { Text(confidence).font(.footnote).foregroundStyle(Color.waveSecondary) }
            Text(detailLine).font(.footnote).foregroundStyle(Color.waveSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .waveCard()
        .accessibilityElement(children: .combine)
    }

    private var outcomeLine: String {
        switch notes.outcome {
        case .matched(let bars): "Beat-matched · \(bars) bars · \(number(mix.plan.length)) seconds"
        case .crossfade: "Crossfade · \(number(mix.plan.length)) seconds"
        case .beatsOff: "Fade · beat matching off"
        case .noBeat: "Fade · no steady beat heard"
        case .temposApart: "Fade · tempos too far apart"
        case .noFit: "Fade · no clean fit"
        case .unheard: "Fade · analysis did not finish in time"
        }
    }

    private var confidenceLine: String? {
        guard notes.oldConfidence != nil || notes.newConfidence != nil else { return nil }
        func percent(_ value: Double?) -> String { value.map { "\(number($0 * 100, digits: 0))%" } ?? "–" }
        return "Beat confidence \(percent(notes.oldConfidence)) → \(percent(notes.newConfidence))"
    }

    private var detailLine: String {
        var parts: [String] = []
        if mix.plan.tempo != 1 { parts.append("Tempo \(number(abs(mix.plan.tempo - 1) * 100))% \(mix.plan.tempo < 1 ? "slower" : "faster")") }
        if let swap = mix.plan.bassSwap { parts.append("Bass swap at \(number(mix.plan.length * swap.at))s") }
        if mix.plan.echoAmount > 0 { parts.append("Echo-out \(number(mix.plan.echoAmount * 100, digits: 0))%") }
        if let old = notes.oldKey, let new = notes.newKey { parts.append("\(old.name) → \(new.name)") }
        return parts.joined(separator: " · ")
    }

    private func graph(_ title: String, calculation: String, note: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WaveSectionTitle(title)
            content().accessibilityHidden(true)
            Text(calculation).font(.subheadline.weight(.semibold)).monospacedDigit()
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.waveSecondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .waveCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: Words

    private func number(_ value: Double, digits: Int = 1) -> String { value.formatted(.number.precision(.fractionLength(0...digits))) }

    private var tempo: String {
        guard let old = notes.oldBPM, let new = notes.newBPM else { return (notes.oldBPM ?? notes.newBPM).map { "\(number($0)) BPM" } ?? "" }
        guard case .matched = notes.outcome else { return "\(number(old)) and \(number(new)) BPM" }
        // 2 when the new song counts double, 0.5 when it counts half.
        let factor = (old / (new * mix.plan.tempo) * 2).rounded() / 2
        return "\(number(old)) ÷ \(factor == 1 ? number(new) : "(\(number(new)) × \(number(factor)))") = \(number(mix.plan.tempo, digits: 3))"
    }

    private var tempoNote: String {
        switch notes.outcome {
        case .matched:
            let change = abs(mix.plan.tempo - 1) * 100
            if change < 0.05 { return "Both songs already have the same tempo." }
            return "The new song plays \(number(change))% \(mix.plan.tempo < 1 ? "slower" : "faster"), then returns to its own tempo."
        case .crossfade: return "A crossfade leaves both songs at their own tempo."
        case .beatsOff: return "Both keep their tempo: Match the Beat is off, or you changed the playback speed."
        case .noBeat: return "One song has no steady beat to match, so they fade."
        case .temposApart:
            guard let old = notes.oldBPM, let new = notes.newBPM else { return "" }
            return "\(number(abs(MixPlanner.tempo(from: old, to: new) - 1) * 100))% apart, too far to match. Both keep their tempo."
        case .noFit: return "The tempos fit, but two singers would have sung over each other, so they fade."
        case .unheard: return "There was no chance to listen to both songs first, so they fade."
        }
    }

    private var length: String {
        let seconds = "\(number(mix.plan.length)) seconds"
        guard case .matched(let bars) = notes.outcome, let old = notes.oldBPM else { return seconds }
        return "\(bars) bars × 4 beats × 60 ÷ \(number(old)) = \(seconds)"
    }

    private var keyNote: String? {
        guard let old = notes.oldKey, let new = notes.newKey else { return nil }
        if old == new { return "Both songs are in \(old.name)." }
        return "\(old.name) and \(new.name) \(old.clashes(with: new) ? "rub against each other" : "sound good together")."
    }

    private var bassNote: String? {
        mix.plan.bassSwap.map { "The bass changes hands after \(number(mix.plan.length * $0.at)) seconds." }
    }
}

private extension Color {
    /// The two lines must differ for everyone, which two covers can't promise.
    static let mixOld = Color(light: 0xEB6834, dark: 0xD95926)
    static let mixNew = Color(light: 0x2A78D6, dark: 0x3987E5)
}

private struct SongRow: View {
    let label: String
    let track: Track
    let color: Color
    let bpm: Double?

    var body: some View {
        HStack(spacing: 12) {
            Artwork(track: track, side: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(label).font(.footnote).foregroundStyle(Color.waveSecondary)
                }
                Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 0) {
                Text(bpm.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–").waveFont(.title).monospacedDigit()
                Text("BPM").font(.caption2).foregroundStyle(Color.waveSecondary)
            }
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Tempo over time. A line is as thick as its song is loud, and dotted while nothing is heard of it yet.
private struct TempoGraph: View {
    let course: MixCourse
    let now: TimeInterval?

    private static let thickness = 11.0

    var body: some View {
        Canvas { context, size in
            let scale = MixScale(course: course, width: size.width), end = course.plan.length
            let known = [course.oldBPM, course.newBPM].compactMap(\.self)
            guard let low = known.min(), let high = known.max() else { return }
            let top = 30.0, bottom = Double(size.height) - 48
            func y(_ bpm: Double) -> Double { high - low < 0.05 ? (top + bottom) / 2 : top + (high - bpm) / (high - low) * (bottom - top) }
            // The new song's line comes from above or from below, and then lies against the other one.
            let side = (course.newBPM ?? 0) >= (course.oldBPM ?? 0) ? 1.0 : -1
            func oldWidth(_ time: TimeInterval) -> Double { time > end ? 0 : Self.thickness * course.volumes(at: time).outgoing }
            func newWidth(_ time: TimeInterval) -> Double { max(2.5, Self.thickness * course.volumes(at: time).incoming) }
            func oldY(_ time: TimeInterval, _ bpm: Double) -> Double { y(bpm) + side * course.meeting(at: time) * newWidth(time) / 2 }
            func newY(_ time: TimeInterval) -> Double { y(course.newTempo(at: time) ?? 0) - side * course.meeting(at: time) * oldWidth(time) / 2 }

            scale.marks(in: context, height: size.height, starts: "Mix starts", ends: "Ends")
            if let bpm = course.oldBPM {
                context.fill(scale.band(from: course.range.lowerBound, to: end, center: { oldY($0, bpm) }, width: oldWidth), with: .color(.mixOld))
                label(bpm, at: CGPoint(x: 0, y: y(bpm) + side * 17), anchor: .leading, in: context)
            }
            if let bpm = course.newBPM {
                context.stroke(
                    scale.line(from: course.range.lowerBound, to: 0, newY), with: .color(.mixNew),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 6])
                )
                context.fill(scale.band(from: 0, to: course.range.upperBound, center: newY, width: newWidth), with: .color(.mixNew))
                if known.count == 1 || high - low >= 0.05 { label(bpm, at: CGPoint(x: 0, y: y(bpm) - side * 15), anchor: .leading, in: context) }
                if course.isMatched { label(bpm, at: CGPoint(x: size.width, y: y(bpm) - side * 15), anchor: .trailing, in: context) }
            }
            if let now {
                scale.playhead(at: now, from: 12, to: size.height - 24, in: context)
                if let bpm = course.oldBPM, now <= end, !course.isMatched || now < 0 { scale.dot(at: now, oldY(now, bpm), .mixOld, in: context) }
                if course.newBPM != nil { scale.dot(at: now, newY(now), .mixNew, in: context) }
            }
        }
    }

    private func label(_ bpm: Double, at point: CGPoint, anchor: UnitPoint, in context: GraphicsContext) {
        let text = Text(bpm.formatted(.number.precision(.fractionLength(0...1)))).font(.caption.weight(.semibold)).foregroundStyle(Color.waveSecondary)
        context.draw(text, at: point, anchor: anchor)
    }
}

private struct VolumeGraph: View {
    let course: MixCourse
    let now: TimeInterval?

    var body: some View {
        Canvas { context, size in
            let scale = MixScale(course: course, width: size.width), floor = Double(size.height) - 8
            func y(_ volume: Double) -> Double { floor - volume * (floor - 8) }
            let songs: [(color: Color, y: (TimeInterval) -> Double)] = [
                (.mixOld, { y(course.volumes(at: $0).outgoing) }), (.mixNew, { y(course.volumes(at: $0).incoming) }),
            ]
            scale.marks(in: context, height: size.height)
            for song in songs {
                let line = scale.line(from: course.range.lowerBound, to: course.range.upperBound, song.y)
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: floor))
                area.addLine(to: CGPoint(x: 0, y: floor))
                context.fill(area, with: .color(song.color.opacity(0.14)))
                context.stroke(line, with: .color(song.color), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            }
            if let now {
                scale.playhead(at: now, from: 0, to: size.height, in: context)
                for song in songs { scale.dot(at: now, song.y(now), song.color, in: context) }
            }
        }
    }
}

/// Places moments of a mix from left to right, the same in both graphs.
private struct MixScale {
    let course: MixCourse
    let width: Double

    private func x(_ time: TimeInterval) -> Double {
        (time - course.range.lowerBound) / (course.range.upperBound - course.range.lowerBound) * width
    }

    private func points(from start: TimeInterval, to end: TimeInterval, _ y: (TimeInterval) -> Double) -> [CGPoint] {
        (0...160).map { step in
            let time = start + (end - start) * Double(step) / 160
            return CGPoint(x: x(time), y: y(time))
        }
    }

    func line(from start: TimeInterval, to end: TimeInterval, _ y: (TimeInterval) -> Double) -> Path {
        Path { $0.addLines(points(from: start, to: end, y)) }
    }

    func band(from start: TimeInterval, to end: TimeInterval, center: (TimeInterval) -> Double, width: (TimeInterval) -> Double) -> Path {
        Path { path in
            path.addLines(points(from: start, to: end) { center($0) - width($0) / 2 } + points(from: start, to: end) { center($0) + width($0) / 2 }.reversed())
            path.closeSubpath()
        }
    }

    func marks(in context: GraphicsContext, height: Double, starts: String? = nil, ends: String? = nil) {
        let names: [(TimeInterval, String?)] = [(0, starts), (course.plan.length, ends)]
        for (time, name) in names {
            context.fill(Path(CGRect(x: x(time), y: 0, width: 1, height: height)), with: .color(.primary.opacity(0.14)))
            guard let name else { continue }
            context.draw(Text(name).font(.caption2).foregroundStyle(Color.waveSecondary), at: CGPoint(x: x(time) + 5, y: height), anchor: .bottomLeading)
        }
    }

    func playhead(at time: TimeInterval, from top: Double, to bottom: Double, in context: GraphicsContext) {
        context.fill(Path(CGRect(x: x(time) - 0.75, y: top, width: 1.5, height: bottom - top)), with: .color(.primary))
    }

    func dot(at time: TimeInterval, _ y: Double, _ color: Color, in context: GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: x(time) - 6, y: y - 6, width: 12, height: 12))
        context.fill(circle, with: .color(color))
        context.stroke(circle, with: .color(.waveCard), lineWidth: 2)
    }
}
