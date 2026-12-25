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
            content.phaseAnimator([1, 0.4]) { view, strength in view.opacity(strength) } animation: { _ in .easeInOut(duration: 1.2) }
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

/// Both songs as they are heard right now, and the arithmetic behind it.
struct MixDetail: View {
    let mix: MixStatus

    private var notes: MixNotes { mix.plan.notes }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !mix.isRunning)) { context in
                let progress = mix.progress(at: context.date)
                let volume = mix.plan.volumes(at: progress), bass = mix.plan.bass(at: progress)
                HStack(alignment: .top, spacing: 12) {
                    Deck(label: "Going out", track: mix.old, bpm: notes.oldBPM, key: notes.oldKey, volume: volume.outgoing, bass: bass.outgoing)
                    Deck(
                        label: "Coming in", track: mix.new, bpm: notes.newBPM.map { $0 * mix.tempo(at: context.date) }, key: notes.newKey,
                        volume: volume.incoming, bass: bass.incoming
                    )
                }
            }
            ConnectedGroup {
                Calculation(title: "Tempo", result: tempo, how: tempoReason)
                Calculation(title: "Length", result: "\(number(mix.plan.length)) seconds", how: lengthReason)
                if let old = notes.oldKey, let new = notes.newKey {
                    Calculation(title: "Keys", result: old == new ? old.name : "\(old.name) → \(new.name)", how: old.clashes(with: new)
                        ? "These keys are far apart and rub against each other." : "These keys are close, so both songs sound good at once.")
                }
                if let swap = mix.plan.bassSwap {
                    Calculation(
                        title: "Bass", result: "Changes hands", how: "Only one song has its low end at a time. The new one takes it over after "
                            + "\(number(mix.plan.length * swap.at)) of \(number(mix.plan.length)) seconds, while a filter thins out the old one."
                    )
                }
            }
        }
    }

    // MARK: Words

    private func number(_ value: Double, digits: Int = 1) -> String { value.formatted(.number.precision(.fractionLength(0...digits))) }

    private var isMatched: Bool { if case .matched = notes.outcome { true } else { false } }

    private var tempo: String {
        guard let old = notes.oldBPM, let new = notes.newBPM else { return (notes.oldBPM ?? notes.newBPM).map { "\(number($0)) BPM" } ?? "Unknown" }
        return isMatched ? "\(number(new)) → \(number(new * mix.plan.tempo)) BPM" : "\(number(old)) and \(number(new)) BPM"
    }

    private var tempoReason: String {
        switch notes.outcome {
        case .matched:
            guard let old = notes.oldBPM, let new = notes.newBPM else { return "" }
            let tempo = mix.plan.tempo
            // 2 when the new song counts double, 0.5 when it counts half.
            let factor = (old / (new * tempo) * 2).rounded() / 2
            let sum = "\(number(old)) ÷ \(factor == 1 ? number(new) : "(\(number(new)) × \(number(factor)))") = \(number(tempo, digits: 3))"
            let change = abs(tempo - 1) * 100
            if change < 0.05 { return "\(sum). Both songs already have the same tempo." }
            return "\(sum). The new song plays \(number(change))% \(tempo < 1 ? "slower" : "faster") so that the beats fall together, "
                + "and then returns to \(number(new)) BPM in \(number(MixPlan.glide)) seconds."
        case .crossfade: return "A crossfade leaves both songs at their own tempo."
        case .beatsOff: return "Both keep their own tempo, since Match the Beat is off or you changed the playback speed."
        case .noBeat: return "One of the songs has no steady beat to match, so they fade."
        case .temposApart:
            guard let old = notes.oldBPM, let new = notes.newBPM else { return "" }
            return "\(number(abs(MixPlanner.tempo(from: old, to: new) - 1) * 100))% apart. More than \(number(MixPlanner.largestStretch * 100))% would change how "
                + "the song sounds, so they fade, with the first bar on the beat."
        case .noFit: return "The tempos fit, but two singers would have sung over each other, so they fade."
        case .unheard: return "There was no chance to listen to both songs first, so they fade."
        }
    }

    private var lengthReason: String {
        if case .matched(let bars) = notes.outcome, let old = notes.oldBPM {
            return "\(bars) bars × 4 beats × 60 ÷ \(number(old)) BPM = \(number(mix.plan.length)) seconds."
        }
        return mix.isAutomatic ? "From how the old song ends and when somebody sings, or the length you chose." : "The length you chose. Short songs get a third of theirs at most."
    }
}

private struct Deck: View {
    let label: String
    let track: Track
    let bpm: Double?
    let key: SongKey?
    let volume: Double
    /// In dB.
    let bass: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote).foregroundStyle(Color.waveSecondary)
            Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(bpm.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–").waveFont(.display).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(key.map { "BPM · \($0.name)" } ?? "BPM").font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1).minimumScaleFactor(0.7)
            meter("Volume", volume)
            meter("Bass", volume * pow(10, bass / 20))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.waveCard, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func meter(_ name: String, _ level: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption2).foregroundStyle(Color.waveSecondary)
            Capsule().fill(Color.waveControl)
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(Color.primary).frame(width: $0.size.width * min(max(level, 0), 1)) }
                }
                .frame(height: 5)
                .clipShape(.capsule)
        }
        .padding(.top, 4)
        .accessibilityHidden(true)
    }
}

private struct Calculation: View {
    let title: String
    let result: String
    let how: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ValueRow(title: title) { Text(result).monospacedDigit().fontWeight(.semibold) }
            Text(how).font(.footnote).foregroundStyle(Color.waveSecondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
        }
    }
}
