import SwiftUI

/// How songs follow each other.
struct MixingView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        @Bindable var settings = services.settings
        WaveScrollPage {
            VStack(alignment: .leading, spacing: 12) {
                WaveSegments(options: SongTransition.allCases, selection: $settings.transition) { $0.rawValue.capitalized }
                Text(note(for: settings.transition)).font(.footnote).foregroundStyle(Color.waveSecondary)
            }
            switch settings.transition {
            case .gapless: EmptyView()
            case .crossfade:
                ConnectedGroup(title: "Crossfade", footer: "Silence at the end of a song is skipped, so you hear all of it. Short songs get a shorter one.") {
                    LengthRow(length: $settings.crossfade, range: 1...12)
                }
            case .automix:
                ConnectedGroup(title: "Length", footer: settings.automixLength == nil
                    ? "Longer when two songs fit well, shorter when they don’t."
                    : settings.matchesBeats ? "Mixes on the beat are rounded to whole bars." : nil) {
                    Toggle("Automatic", isOn: Binding { settings.automixLength == nil } set: { settings.automixLength = $0 ? nil : 12 }).waveToggle()
                    if let length = settings.automixLength {
                        LengthRow(length: Binding { length } set: { settings.automixLength = $0 }, range: 4...30)
                    }
                }
                ConnectedGroup(footer: "Brings the next song to the tempo of this one when they are close, then lets it return to its own. Without it, songs only fade.") {
                    Toggle("Match the Beat", isOn: $settings.matchesBeats).waveToggle()
                }
                ConnectedGroup(title: "Intensity", footer: intensityNote(for: settings.automixIntensity)) {
                    WaveSegments(options: AutomixIntensity.allCases, selection: $settings.automixIntensity) {
                        $0 == .dj ? "DJ" : $0.rawValue.capitalized
                    }
                }
                ConnectedGroup(title: "Smart Arrange", footer: "Like Spotify: orders what is coming next by tempo, key and energy so Automix transitions land. Albums played in order are left alone.") {
                    Toggle("Smart Arrange", isOn: $settings.smartArrange).waveToggle()
                    if settings.smartArrange, let note = services.player.smartArrangeNote {
                        Text(note).font(.footnote).foregroundStyle(Color.waveSecondary)
                    }
                }
            }
            if let mix = services.player.lastMix {
                VStack(alignment: .leading, spacing: 12) {
                    WaveSectionTitle(mix.isRunning ? "Right Now" : "Last Mix")
                    MixDetail(mix: mix)
                }
            }
        }
        .navigationTitle("Between Songs")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.snappy, value: settings.transition)
        .animation(.snappy, value: settings.automixLength == nil)
    }

    private func intensityNote(for intensity: AutomixIntensity) -> String {
        switch intensity {
        case .subtle: "Short, gentle blends. Songs are barely stretched and the bass barely moves."
        case .balanced: "Musical blends like Apple Music: up to 16 bars, echo-out, quiet intros and outros cued past, singers given room."
        case .dj: "Full DJ: up to 32-bar beat-matched blends, widest tempo stretch, deepest bass swap and echo-out."
        }
    }

    private func note(for transition: SongTransition) -> String {
        switch transition {
        case .gapless: "Songs follow each other without a pause."
        case .crossfade: "Songs fade into each other. Albums played in order stay as they are."
        case .automix: "Listens ahead and mixes songs like a DJ. Albums played in order stay as they are."
        }
    }
}

private struct LengthRow: View {
    @Binding var length: Double
    let range: ClosedRange<Double>

    var body: some View {
        let text = Duration.seconds(length).formatted(.units(allowed: [.seconds], width: .wide))
        VStack(spacing: 0) {
            ValueRow(title: "Length") {
                Text(text).monospacedDigit().foregroundStyle(Color.waveSecondary).contentTransition(.numericText(value: length))
            }
            Slider(value: $length, in: range, step: 1) {
                Text("Length")
            } minimumValueLabel: {
                Text(range.lowerBound.formatted())
            } maximumValueLabel: {
                Text(range.upperBound.formatted())
            }
            .font(.footnote)
            .foregroundStyle(Color.waveSecondary)
            .accessibilityValue(text)
            .padding(.bottom, 6)
        }
        .sensoryFeedback(.selection, trigger: length)
    }
}
