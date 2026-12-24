import Charts
import SwiftUI

struct EqualizerView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Leaves a cut-off band at the edge of every phone, which shows that there are more.
    @ScaledMetric(relativeTo: .caption) private var bandWidth: CGFloat = 52

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Group {
                Section {
                    presetPicker(settings)
                }
                Section {
                    ResponseChart(points: responseCurve(settings.equalizer.gains))
                        .frame(height: Metrics.cardArtwork)
                        .listRowSeparator(.hidden)
                    ViewThatFits(in: .horizontal) {
                        bands($settings.equalizer.gains)
                        ScrollView(.horizontal) { bands($settings.equalizer.gains) }
                            .scrollIndicators(.hidden)
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
                }
                Section {
                    LabeledContent("Preamp", value: "\(gainLabel(settings.equalizer.preamp)) dB")
                        .accessibilityHidden(true)
                    Slider(value: halfSteps($settings.equalizer.preamp), in: EqualizerSettings.gainRange) {
                        Text("Preamp")
                    }
                    .accessibilityValue("\(gainLabel(settings.equalizer.preamp)) decibels")
                    .listRowSeparator(.hidden)
                } footer: {
                    Text("Lower this if raised bands sound distorted.")
                }
            }
            .disabled(!settings.equalizer.isEnabled)
        }
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Toggle("Equalizer", isOn: $settings.equalizer.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func presetPicker(_ settings: AppSettings) -> some View {
        let selection = Binding<EqualizerPreset?> {
            EqualizerPreset.matching(settings.equalizer.gains)
        } set: { preset in
            guard let preset else { return }
            withAnimation(reduceMotion ? nil : .smooth) { settings.equalizer.gains = preset.gains }
        }
        return Picker("Preset", selection: selection) {
            if selection.wrappedValue == nil { Text("Custom").tag(EqualizerPreset?.none) }
            ForEach(EqualizerPreset.all) { Text($0.name).tag(Optional($0)) }
        }
    }

    private func bands(_ gains: Binding<[Double]>) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(EqualizerSettings.frequencies.enumerated()), id: \.offset) { index, frequency in
                BandSlider(frequency: frequency, gain: gains[index])
                    .frame(minWidth: max(Metrics.minTapTarget, bandWidth), maxWidth: .infinity)
            }
        }
    }

    // A stepped `Slider` would draw a tick for each of its 49 steps.
    private func halfSteps(_ value: Binding<Double>) -> Binding<Double> {
        Binding { value.wrappedValue } set: { value.wrappedValue = ($0 * 2).rounded() / 2 }
    }
}

private struct ResponseChart: View {
    let points: [ResponsePoint]

    var body: some View {
        Chart(points) { point in
            AreaMark(x: .value("Frequency", point.frequency), yStart: .value("Zero", 0), yEnd: .value("Gain", point.gain))
                .foregroundStyle(Color.accentColor.opacity(0.16))
            LineMark(x: .value("Frequency", point.frequency), y: .value("Gain", point.gain))
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .chartXScale(domain: 20.0...20_000, type: .log)
        // One dB of room, so the line is not cut in half at the limits.
        .chartYScale(domain: -13.0...13)
        .chartXAxis {
            AxisMarks(values: [100.0, 1_000, 10_000]) { value in
                AxisGridLine()
                AxisValueLabel { Text("\(frequencyLabel(value.as(Double.self) ?? 0)) Hz") }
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

private struct BandSlider: View {
    private static let trackHeight: CGFloat = 200
    private static let knob = CGSize(width: 24, height: 38)

    let frequency: Double
    @Binding var gain: Double
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let range = EqualizerSettings.gainRange
        let pointsPerDecibel = (Self.trackHeight - Self.knob.height) / (range.upperBound - range.lowerBound)
        let offset = -gain * pointsPerDecibel
        VStack(spacing: 4) {
            Text(gainLabel(gain)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            ZStack {
                Capsule().fill(.quaternary).frame(width: 6)
                Capsule().fill(.tint).frame(width: 6, height: abs(offset)).offset(y: offset / 2)
                Capsule().fill(.white)
                    .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                    .frame(width: Self.knob.width, height: Self.knob.height)
                    .offset(y: offset)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.trackHeight)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(.rect)
            .gesture(VerticalDrag(isEnabled: isEnabled, pointsPerDecibel: pointsPerDecibel, gain: $gain))
            Text(frequencyLabel(frequency)).font(.caption)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Measurement(value: frequency, unit: UnitFrequency.hertz).formatted(.measurement(width: .wide, usage: .asProvided)))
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
private struct VerticalDrag: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let pointsPerDecibel: Double
    @Binding var gain: Double

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var startGain = 0.0

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            context.coordinator.startGain = gain
        case .changed, .ended:
            gain = draggedGain(context.coordinator.startGain - recognizer.translation(in: recognizer.view).y / pointsPerDecibel)
        default:
            break
        }
    }
}
