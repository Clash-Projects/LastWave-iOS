import Charts
import SwiftUI

struct EqualizerView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var bandWidth: CGFloat = 52

    var body: some View {
        @Bindable var settings = services.settings
        WaveScrollPage {
            ConnectedGroup {
                Toggle("Equalizer", isOn: $settings.equalizer.isEnabled).waveToggle()
            }
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Presets")
                presets(settings)
                    // Chips run off both edges of the screen.
                    .padding(.horizontal, -Metrics.margin)
            }
            .modifier(OffState(isOn: settings.equalizer.isEnabled))
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Response")
                VStack(spacing: Metrics.gridGap) {
                    ResponseChart(points: responseCurve(settings.equalizer.gains))
                        .frame(height: Metrics.cardArtwork)
                        .padding(.horizontal, 16)
                    ViewThatFits(in: .horizontal) {
                        faders($settings.equalizer)
                        ScrollView(.horizontal) { faders($settings.equalizer) }.scrollIndicators(.hidden)
                    }
                }
                .padding(.vertical, 16)
                .background(Color.waveCard)
                .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                Text("Lower the preamp if raised bands sound distorted.")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
            }
            .modifier(OffState(isOn: settings.equalizer.isEnabled))
            parametric(settings)
        }
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Hand-placed filters (frequency, gain, Q, shape), up to 10, running
    /// after the graphic bands. AutoEQ profiles can be copied in from
    /// Headphones, then fine-tuned here.
    @ViewBuilder
    private func parametric(_ settings: AppSettings) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Parametric EQ")
            ConnectedGroup(footer: "Each filter sits exactly where you put it: shape, frequency, gain and width (Q). Runs with the graphic equalizer above; AutoEQ headphone profiles can be loaded into these filters from Headphones.") {
                Toggle("Parametric EQ", isOn: Binding(get: { settings.parametricEnabled }, set: { settings.parametricEnabled = $0 })).waveToggle()
                if settings.parametricEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Preamp")
                            Spacer()
                            Text("\(gainLabel(settings.parametricPreamp)) dB").foregroundStyle(Color.waveSecondary).monospacedDigit()
                        }
                        Slider(value: Binding(get: { settings.parametricPreamp }, set: { settings.parametricPreamp = $0 }), in: -12...12, step: 0.5)
                    }
                    ForEach(Array(settings.parametricFilters.enumerated()), id: \.offset) { index, filter in
                        parametricRow(settings, index: index, filter: filter)
                    }
                    if settings.parametricFilters.count < 10 {
                        Button {
                            settings.parametricFilters.append(SoundFilter(shape: .peak, frequency: 1_000, gain: 0, quality: 1))
                        } label: {
                            Label("Add Filter", systemImage: "plus.circle")
                        }
                    }
                    if !settings.parametricFilters.isEmpty {
                        Button("Remove All Filters", role: .destructive) { settings.parametricFilters = [] }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func parametricRow(_ settings: AppSettings, index: Int, filter: SoundFilter) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Menu {
                    Picker("Shape", selection: Binding(
                        get: { filter.shape },
                        set: { if settings.parametricFilters.indices.contains(index) { settings.parametricFilters[index].shape = $0 } }
                    )) {
                        ForEach(SoundFilter.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(filter.shape.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Color.waveSecondary)
                }
                Spacer(minLength: 0)
                Text("\(frequencyLabel(filter.frequency))Hz · \(gainLabel(filter.gain)) dB · Q \(filter.quality.formatted(.number.precision(.fractionLength(2))))")
                    .font(.footnote).foregroundStyle(Color.waveSecondary).monospacedDigit()
                Button(role: .destructive) {
                    if settings.parametricFilters.indices.contains(index) { settings.parametricFilters.remove(at: index) }
                } label: {
                    Image(systemName: "trash").foregroundStyle(Color.waveSecondary)
                }
                .accessibilityLabel("Remove filter \(index + 1)")
            }
            HStack(spacing: 8) {
                Text("Freq").font(.caption).foregroundStyle(Color.waveSecondary).frame(width: 36, alignment: .leading)
                Slider(value: Binding(
                    get: { log10(max(filter.frequency, 20)) },
                    set: { if settings.parametricFilters.indices.contains(index) { settings.parametricFilters[index].frequency = pow(10, $0) } }
                ), in: log10(20.0)...log10(20_000.0))
            }
            HStack(spacing: 8) {
                Text("Gain").font(.caption).foregroundStyle(Color.waveSecondary).frame(width: 36, alignment: .leading)
                Slider(value: Binding(
                    get: { filter.gain },
                    set: { if settings.parametricFilters.indices.contains(index) { settings.parametricFilters[index].gain = $0 } }
                ), in: -12...12, step: 0.5)
            }
            HStack(spacing: 8) {
                Text("Q").font(.caption).foregroundStyle(Color.waveSecondary).frame(width: 36, alignment: .leading)
                Slider(value: Binding(
                    get: { filter.quality },
                    set: { if settings.parametricFilters.indices.contains(index) { settings.parametricFilters[index].quality = $0 } }
                ), in: 0.1...18, step: 0.1)
            }
        }
        .padding(.vertical, 4)
    }

    private func presets(_ settings: AppSettings) -> some View {
        let current = EqualizerPreset.matching(settings.equalizer.gains)
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if current == nil { Text("Custom").waveChip(isOn: true).accessibilityAddTraits(.isSelected) }
                ForEach(EqualizerPreset.all) { preset in
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) { settings.equalizer.gains = preset.gains }
                    } label: {
                        Text(preset.name).waveChip(isOn: preset == current)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(preset == current ? .isSelected : [])
                }
            }
            .padding(.horizontal, Metrics.margin)
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: current)
    }

    private func faders(_ equalizer: Binding<EqualizerSettings>) -> some View {
        HStack(spacing: 0) {
            fader("Pre", spoken: "Preamp", gain: equalizer.preamp)
            Rectangle().fill(Color.waveControl).frame(width: 1)
            ForEach(Array(EqualizerSettings.frequencies.enumerated()), id: \.offset) { index, frequency in
                fader(frequencyLabel(frequency), spoken: spokenFrequency(frequency), gain: equalizer.gains[index])
            }
        }
        .padding(.horizontal, 8)
    }

    private func fader(_ label: String, spoken: String, gain: Binding<Double>) -> some View {
        Fader(label: label, spokenLabel: spoken, gain: gain)
            .frame(minWidth: max(Metrics.minTapTarget, bandWidth), maxWidth: .infinity)
    }

    private func spokenFrequency(_ frequency: Double) -> String {
        Measurement(value: frequency, unit: UnitFrequency.hertz).formatted(.measurement(width: .wide, usage: .asProvided))
    }
}

private struct OffState: ViewModifier {
    let isOn: Bool
    func body(content: Content) -> some View { content.disabled(!isOn).compositingGroup().opacity(isOn ? 1 : 0.4) }
}

private struct ResponseChart: View {
    let points: [ResponsePoint]

    var body: some View {
        Chart(points) { point in
            AreaMark(x: .value("Frequency", point.frequency), yStart: .value("Zero", 0), yEnd: .value("Gain", point.gain))
                .foregroundStyle(Color.waveAccent.opacity(0.16))
            LineMark(x: .value("Frequency", point.frequency), y: .value("Gain", point.gain))
                .foregroundStyle(Color.waveAccent)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .chartXScale(domain: 20.0...20_000, type: .log)
        // One dB of room, so the line is not cut in half at the limits.
        .chartYScale(domain: -13.0...13)
        .chartXAxis {
            AxisMarks(values: [100.0, 1_000, 10_000]) { value in
                AxisGridLine()
                AxisValueLabel(anchor: .top) { Text(frequencyLabel(value.as(Double.self) ?? 0)) }
            }
        }
        .chartYAxis {
            AxisMarks(values: [-12.0, 0, 12]) { value in
                AxisGridLine()
                AxisValueLabel { Text("\(gainLabel(value.as(Double.self) ?? 0)) dB") }
            }
        }
        // The sliders below say the same thing, band by band.
        .accessibilityHidden(true)
    }
}

/// Upright slider that fills from zero.
private struct Fader: View {
    private static let trackHeight: CGFloat = 200
    private static let knobHeight: CGFloat = 12

    let label: String
    let spokenLabel: String
    @Binding var gain: Double
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let range = EqualizerSettings.gainRange
        let pointsPerDecibel = (Self.trackHeight - Self.knobHeight) / (range.upperBound - range.lowerBound)
        let offset = -gain * pointsPerDecibel
        VStack(spacing: 8) {
            Text(gainLabel(gain)).monospacedDigit().foregroundStyle(Color.waveSecondary)
            ZStack {
                Capsule().fill(Color.waveControl).frame(width: 14)
                Rectangle().fill(Color.waveAccent).frame(width: 14, height: abs(offset)).offset(y: offset / 2)
                // The ring in the card's colour parts the knob from the fill.
                Capsule().fill(Color.waveAccent).padding(3).background(Color.waveCard, in: .capsule)
                    .frame(width: 36, height: Self.knobHeight)
                    .offset(y: offset)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.trackHeight)
            .contentShape(.rect)
            .overlay { VerticalDrag(isEnabled: isEnabled, pointsPerDecibel: pointsPerDecibel, gain: $gain) }
            Text(label)
        }
        .font(.caption)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityValue("\(gainLabel(gain)) decibels")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: gain = steppedGain(gain, up: true)
            case .decrement: gain = steppedGain(gain, up: false)
            @unknown default: break
            }
        }
    }
}

/// UIKit's recognizer can leave sideways drags to the row of bands and win upright ones from the page; `DragGesture` can't.
private struct VerticalDrag: UIViewRepresentable {
    let isEnabled: Bool
    let pointsPerDecibel: Double
    @Binding var gain: Double

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var drag: VerticalDrag
        private var startGain = 0.0

        init(_ drag: VerticalDrag) { self.drag = drag }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }

        @objc func move(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                startGain = drag.gain
            case .changed, .ended:
                drag.gain = draggedGain(startGain - recognizer.translation(in: recognizer.view).y / drag.pointsPerDecibel)
            default:
                break
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.drag = self
        view.isUserInteractionEnabled = isEnabled
    }
}
