import AVKit
import SwiftUI

extension PlayerControlling {
    var failureMessage: String? {
        if case .failed(let message) = state { message } else { nil }
    }

    /// Loading the next song is not a pause.
    var looksPlaying: Bool { state == .playing || state == .loading }
}

/// A clock time such as "3:07" or "1:02:45".
func playbackTime(_ seconds: TimeInterval) -> String {
    let whole = seconds.isFinite ? max(0, seconds.rounded(.down)) : 0
    return Duration.seconds(whole).formatted(.time(pattern: whole >= 3600 ? .hourMinuteSecond : .minuteSecond))
}

// MARK: - Buttons

/// A button on the cover's colours: a veil of the text colour instead of a grey surface.
struct PlayerButtonStyle: ButtonStyle {
    /// Place in a row of connected buttons.
    enum Shape { case whole, leading, trailing }

    var shape = Shape.whole
    /// Nil fills the width it is offered.
    var width: CGFloat?
    var height: CGFloat
    var isOn = false
    var isClear = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: width == nil ? 18 : height * 0.4, weight: .semibold))
            .foregroundStyle(isOn ? Color.waveOnAccent : Color.primary)
            .frame(minWidth: width, maxWidth: width ?? .infinity)
            .frame(height: height)
            .background(isOn ? Color.waveAccent : Color.primary.opacity(isClear ? 0 : 0.1), in: outline)
            .contentShape(.rect)
            .modifier(PressEffect(isPressed: configuration.isPressed))
            .animation(.snappy, value: isOn)
    }

    private var outline: UnevenRoundedRectangle {
        let leading = isOn || shape == .whole || shape == .leading ? height / 2 : Metrics.innerRadius
        let trailing = isOn || shape == .whole || shape == .trailing ? height / 2 : Metrics.innerRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: leading, bottomLeadingRadius: leading, bottomTrailingRadius: trailing, topTrailingRadius: trailing,
            style: .continuous
        )
    }
}

/// The wide Play or Pause pill. It gets squarer while playing.
private struct PlayPillStyle: ButtonStyle {
    let isPlaying: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .waveFont(.section)
            .lineLimit(1)
            .foregroundStyle(Color.waveOnAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(Color.waveAccent, in: .rect(cornerRadius: isPlaying ? 22 : 32, style: .continuous))
            .contentShape(.rect)
            .modifier(PressEffect(isPressed: configuration.isPressed))
            .animation(.snappy(extraBounce: 0.15), value: isPlaying)
    }
}

private struct PressEffect: ViewModifier {
    let isPressed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(isPressed ? 0.8 : 1)
            .animation(.snappy(duration: 0.2), value: isPressed)
    }
}

/// Play, pause and skip: a symbol with its name and a light tap. The button style decides whether the name shows.
struct HapticButton: View {
    let title: String
    let symbol: String
    var isBusy = false
    let action: () -> Void

    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .animation(.snappy, value: symbol)
                    .opacity(isBusy ? 0 : 1)
                    .overlay { if isBusy { ProgressView().tint(Color.waveOnAccent) } }
            }
        }
        .accessibilityLabel(title)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

struct PlayPauseButton<Style: ButtonStyle>: View {
    let style: Style

    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        HapticButton(
            title: player.looksPlaying ? "Pause" : "Play",
            symbol: player.looksPlaying ? "pause.fill" : "play.fill",
            isBusy: player.state == .loading
        ) { player.togglePlayPause() }
            .buttonStyle(style)
    }
}

struct TransportRow: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        HStack(spacing: 12) {
            Group {
                // Nobody wants to lose an hour-long episode to a tap; the queue still changes it.
                if player.current?.podcast != nil {
                    HapticButton(title: "Back 15 Seconds", symbol: "gobackward.15") { player.seek(to: max(0, player.livePosition(at: .now) - 15)) }
                } else {
                    HapticButton(title: "Previous", symbol: "backward.end.fill") { player.previous() }
                }
            }
            .buttonStyle(PlayerButtonStyle(width: 60, height: 60))
            PlayPauseButton(style: PlayPillStyle(isPlaying: player.looksPlaying))
            Group {
                if player.current?.podcast != nil {
                    HapticButton(title: "Forward 30 Seconds", symbol: "goforward.30") {
                        player.seek(to: min(player.duration, player.livePosition(at: .now) + 30))
                    }
                } else {
                    HapticButton(title: "Next", symbol: "forward.end.fill") { player.next() }
                }
            }
            .buttonStyle(PlayerButtonStyle(width: 60, height: 60))
        }
    }
}

private struct ShuffleButton: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let isOn = services.player.isShuffled
        Button("Shuffle", systemImage: "shuffle") { services.player.setShuffled(!isOn) }
            .buttonStyle(PlayerButtonStyle(shape: .leading, height: BottomRow.height, isOn: isOn))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct RepeatButton: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let mode = services.player.repeatMode
        Button("Repeat", systemImage: mode == .one ? "repeat.1" : "repeat") {
            switch mode {
            case .off: services.player.setRepeatMode(.all)
            case .all: services.player.setRepeatMode(.one)
            case .one: services.player.setRepeatMode(.off)
            }
        }
        .buttonStyle(PlayerButtonStyle(shape: .trailing, height: BottomRow.height, isOn: mode != .off))
        .accessibilityValue(mode == .off ? "Off" : mode == .all ? "All Songs" : "This Song")
    }
}

/// Three connected pills; AirPlay and the queue share the middle one.
struct BottomRow: View {
    fileprivate static let height: CGFloat = 52

    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isQueueOpen = navigator.nowPlayingPanel == .queue
        HStack(spacing: Metrics.connectedGap) {
            ShuffleButton()
            HStack(spacing: 0) {
                // The symbol grows with the view; at this size it matches its neighbours.
                AirPlayButton()
                    .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                    .frame(maxWidth: .infinity)
                Button("Queue", systemImage: "list.bullet") {
                    withAnimation(reduceMotion ? nil : .smooth) { navigator.nowPlayingPanel = isQueueOpen ? nil : .queue }
                }
                .buttonStyle(PlayerButtonStyle(height: Self.height, isOn: isQueueOpen, isClear: true))
                .accessibilityAddTraits(isQueueOpen ? .isSelected : [])
            }
            .background(Color.primary.opacity(0.1), in: .rect(cornerRadius: Metrics.innerRadius, style: .continuous))
            RepeatButton()
        }
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .label
        view.activeTintColor = .label
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

// MARK: - Seek bar

/// The only part of the controls that reads the position, so nothing else redraws as the song moves.
struct SeekBar: View {
    private struct Drag: Equatable {
        var origin: TimeInterval
        var target: TimeInterval
    }

    let color: Color

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var drag: Drag?
    @State private var releases = 0
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        let player = services.player
        let duration = player.duration
        let position = drag?.target ?? min(max(0, player.position), duration)
        VStack(spacing: 4) {
            bar(position: position, duration: duration)
            HStack(spacing: 8) {
                Text(playbackTime(position))
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .allowsHitTesting(false)
                QualityLabel().layoutPriority(1)
                Text(duration > 0 ? "-" + playbackTime(duration.rounded(.down) - position.rounded(.down)) : "--:--")
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .allowsHitTesting(false)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
        }
        .onChange(of: drag) { old, new in
            guard new == nil, let old, old.target != old.origin else { return }
            player.seek(to: old.target)
            releases += 1
        }
        .sensoryFeedback(.selection, trigger: releases)
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange).map({ _ in () }) {
                isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }

    private func bar(position: TimeInterval, duration: TimeInterval) -> some View {
        let player = services.player
        let ripples = player.isPlaying && drag == nil && !reduceMotion && !isLowPower
        return GeometryReader { proxy in
            let width = proxy.size.width
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !ripples)) { context in
                WaveTrack(
                    progress: duration > 0 ? position / duration : 0,
                    amplitude: ripples ? 1 : 0,
                    knob: drag == nil ? 16 : 24,
                    phase: context.date.timeIntervalSinceReferenceDate,
                    color: color
                )
                .animation(.smooth, value: ripples)
                .animation(.snappy, value: drag == nil)
            }
            .contentShape(Rectangle().inset(by: -6))
            .gesture(
                DragGesture(minimumDistance: 0).updating($drag) { value, state, _ in
                    guard duration > 0, width > 0 else { return }
                    let origin = state?.origin ?? position
                    let target = origin + Double(value.translation.width / width) * duration
                    state = Drag(origin: origin, target: min(max(0, target), duration))
                }
            )
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityLabel("Track Position")
        .accessibilityValue("\(spoken(position)) of \(spoken(duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: player.seek(to: min(player.position + 10, duration))
            case .decrement: player.seek(to: max(player.position - 10, 0))
            @unknown default: break
            }
        }
    }

    private func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

/// LastWave's wave up to the knob, a thin line after it.
private struct WaveTrack: View, Animatable {
    let progress: Double
    /// 1 while it ripples, 0 when it lies flat.
    var amplitude: Double
    var knob: Double
    let phase: TimeInterval
    let color: Color

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(amplitude, knob) }
        set { (amplitude, knob) = (newValue.first, newValue.second) }
    }

    var body: some View {
        Canvas { context, size in
            let middle = Double(size.height) / 2
            // The knob stays inside the bar at both ends.
            let x = 8 + (Double(size.width) - 16) * progress
            var rest = Path()
            rest.move(to: CGPoint(x: x, y: middle))
            rest.addLine(to: CGPoint(x: size.width - 2, y: middle))
            context.stroke(rest, with: .color(.primary.opacity(0.22)), style: StrokeStyle(lineWidth: 4, lineCap: .round))

            if amplitude > 0 {
                context.stroke(wave(to: x, middle: middle, height: 9, length: 74, speed: 2.6), with: .color(color.opacity(0.45)), lineWidth: 1.5)
                context.stroke(wave(to: x, middle: middle, height: 6, length: 41, speed: 3.7), with: .color(color.opacity(0.45)), lineWidth: 1.5)
            }
            context.stroke(
                wave(to: x, middle: middle, height: 7, length: 56, speed: 3.1), with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round)
            )
            context.fill(Path(ellipseIn: CGRect(x: x - knob / 2, y: middle - knob / 2, width: knob, height: knob)), with: .color(color))
        }
    }

    private func wave(to end: Double, middle: Double, height: Double, length: Double, speed: Double) -> Path {
        let start = 2.0
        var path = Path()
        path.move(to: CGPoint(x: start, y: middle))
        guard amplitude > 0 else {
            path.addLine(to: CGPoint(x: end, y: middle))
            return path
        }
        for x in stride(from: start, to: end, by: 2) {
            // Grows out of the line at both ends.
            let edge = min(1, (x - start) / 28, (end - x) / 28)
            let swell = edge * edge * (3 - 2 * edge)
            let ripple = sin(x / length * 2 * .pi - phase * speed)
            path.addLine(to: CGPoint(x: x, y: middle + ripple * height * amplitude * swell))
        }
        path.addLine(to: CGPoint(x: end, y: middle))
        return path
    }
}

private struct QualityLabel: View {
    @Environment(AppServices.self) private var services
    @State private var showsDetail = false

    var body: some View {
        if let quality = services.player.streamQuality {
            Button { showsDetail = true } label: {
                ViewThatFits(in: .horizontal) {
                    Text(quality.playerLabel).fixedSize()
                    Text(quality.shortLabel).fixedSize()
                }
                .font(.caption2.weight(.semibold))
                .contentShape(Rectangle().inset(by: -14))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows audio details")
            .popover(isPresented: $showsDetail) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(quality.badge).waveFont(.section)
                    Text(quality.detail).font(.subheadline)
                    if let provider = services.player.streamProvider {
                        Text("From \(provider)").font(.footnote).foregroundStyle(Color.secondary)
                    }
                }
                .foregroundStyle(Color.primary)
                .padding()
                .presentationCompactAdaptation(.popover)
            }
        }
    }
}

extension StreamQuality {
    /// For example "Hi-Res Lossless · 24/96".
    var playerLabel: String {
        guard isLossless, let bitDepth, let sampleRate else { return badge }
        return "\(badge) · \(bitDepth)/\((sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1))))"
    }

    /// For large text, for example "Hi-Res".
    var shortLabel: String { badge == "Hi-Res Lossless" ? "Hi-Res" : badge }
}

// MARK: - Menus

struct SpeedPicker: View {
    @Environment(AppServices.self) private var services

    private static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        let rate = Binding { services.player.rate } set: { services.player.setRate($0) }
        Picker("Playback Speed", systemImage: "gauge.with.dots.needle.67percent", selection: rate) {
            ForEach(Self.rates, id: \.self) { rate in
                Text("\(rate.formatted())×").tag(rate)
            }
        }
        .pickerStyle(.menu)
    }
}

/// Contents of the sleep timer menus.
struct SleepTimerOptions: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        Section {
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                Button(minutes == 60 ? "1 Hour" : "\(minutes) Minutes") {
                    player.setSleepTimer(.at(Date(timeIntervalSinceNow: Double(minutes) * 60)))
                }
            }
            Button("End of Song") { player.setSleepTimer(.endOfTrack) }
        } header: {
            switch player.sleepTimer {
            case .at(let date): Text("Music Stops at \(date, format: .dateTime.hour().minute())")
            case .endOfTrack: Text("Music Stops After This Song")
            case nil: Text("Stop Playing In")
            }
        }
        if player.sleepTimer != nil {
            Button("Turn Off Timer", systemImage: "xmark", role: .destructive) { player.setSleepTimer(nil) }
        }
    }
}
