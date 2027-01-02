import AVKit
import MediaPlayer
import SwiftUI
import UIKit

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
            // Square buttons (Like) are true circles in every state —
            // background, content shape (highlight/focus trace) and clip —
            // so no rectangular plate can appear, pressed or not.
            .background(isOn ? Color.waveAccent : Color.primary.opacity(isClear ? 0 : 0.1), in: isRound ? AnyShape(Circle()) : AnyShape(outline))
            .contentShape(isRound ? AnyShape(Circle()) : AnyShape(outline))
            .clipShape(isRound ? AnyShape(Circle()) : AnyShape(outline))
            .modifier(PressEffect(isPressed: configuration.isPressed))
            .animation(.snappy, value: isOn)
    }

    private var isRound: Bool { shape == .whole && width != nil && width == height }

    private var outline: UnevenRoundedRectangle {
        let leading = isOn || shape == .whole || shape == .leading ? height / 2 : Metrics.innerRadius
        let trailing = isOn || shape == .whole || shape == .trailing ? height / 2 : Metrics.innerRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: leading, bottomLeadingRadius: leading, bottomTrailingRadius: trailing, topTrailingRadius: trailing,
            style: .continuous
        )
    }
}

/// Bare symbols, as in Apple's player.
struct TransportStyle: ButtonStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: size))
            .foregroundStyle(Color.primary)
            .frame(minWidth: Metrics.minTapTarget, maxWidth: .infinity, minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
            .modifier(PressEffect(isPressed: configuration.isPressed))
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

/// Play, pause and skip: a symbol with a light tap.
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
                    .overlay {
                        if isBusy {
                            ProgressView()
                                .controlSize(.regular)
                                .frame(width: 28, height: 28)
                        }
                    }
            }
        }
        .accessibilityLabel(title)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

struct PlayPauseButton: View {
    let size: CGFloat

    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        HapticButton(
            title: player.looksPlaying ? "Pause" : "Play",
            symbol: player.looksPlaying ? "pause.fill" : "play.fill",
            isBusy: player.state == .loading
        ) { player.togglePlayPause() }
            .buttonStyle(TransportStyle(size: size))
    }
}

struct TransportRow: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        HStack(spacing: 0) {
            Group {
                // Nobody wants to lose an hour-long episode to a tap; the queue still changes it.
                if player.current?.podcast != nil {
                    HapticButton(title: "Back 15 Seconds", symbol: "gobackward.15") { player.seek(to: max(0, player.livePosition(at: .now) - 15)) }
                } else {
                    HapticButton(title: "Previous", symbol: "backward.fill") { player.previous() }
                }
            }
            .buttonStyle(TransportStyle(size: 36))
            PlayPauseButton(size: 54)
            Group {
                if player.current?.podcast != nil {
                    HapticButton(title: "Forward 30 Seconds", symbol: "goforward.30") {
                        player.seek(to: min(player.duration, player.livePosition(at: .now) + 30))
                    }
                } else {
                    HapticButton(title: "Next", symbol: "forward.fill") { player.next() }
                }
            }
            .buttonStyle(TransportStyle(size: 36))
        }
        // Within reach of one thumb, and not spread over the whole width.
        // Fixed height: loading spinner swaps in as an overlay, never resizes the row.
        .frame(maxWidth: 320)
        .frame(height: 72)
    }
}

/// Apple Music bottom row: five evenly spaced bare icons, no segmented pills.
private struct BottomIconStyle: ButtonStyle {
    var isOn = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(isOn ? Color.waveAccent : Color.primary.opacity(0.85))
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .overlay(alignment: .bottom) {
                if isOn { Circle().fill(Color.waveAccent).frame(width: 5, height: 5) }
            }
            .contentShape(.rect)
            .modifier(PressEffect(isPressed: configuration.isPressed))
            .animation(.snappy, value: isOn)
    }
}

private struct ShuffleButton: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        let isOn = services.player.isShuffled
        Button("Shuffle", systemImage: "shuffle") { services.player.setShuffled(!isOn) }
            .buttonStyle(BottomIconStyle(isOn: isOn))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityValue(isOn ? "On" : "Off")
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
        .buttonStyle(BottomIconStyle(isOn: mode != .off))
        .accessibilityAddTraits(mode != .off ? .isSelected : [])
        .accessibilityValue(mode == .off ? "Off" : mode == .all ? "All Songs" : "This Song")
    }
}

/// Shuffle | AirPlay | Lyrics | Queue | Repeat, equal widths like Apple Music.
struct BottomRow: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var findingBestPart = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let panel = navigator.nowPlayingPanel
        HStack(spacing: 0) {
            ShuffleButton()
            AirPlayButton()
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .accessibilityLabel("AirPlay")
            Button("Lyrics", systemImage: "quote.bubble") {
                withAnimation(reduceMotion ? nil : .smooth) { navigator.nowPlayingPanel = panel == .lyrics ? nil : .lyrics }
            }
            .buttonStyle(BottomIconStyle(isOn: panel == .lyrics))
            .accessibilityAddTraits(panel == .lyrics ? .isSelected : [])
            Button("Queue", systemImage: "list.bullet") {
                withAnimation(reduceMotion ? nil : .smooth) { navigator.nowPlayingPanel = panel == .queue ? nil : .queue }
            }
            .buttonStyle(BottomIconStyle(isOn: panel == .queue))
            .accessibilityAddTraits(panel == .queue ? .isSelected : [])
            RepeatButton()
            if services.settings.bestPartButton {
                Button("Best Part", systemImage: findingBestPart ? "hourglass" : "flame.fill") {
                    findingBestPart = true
                    Task {
                        _ = await services.player.jumpToBestPart()
                        findingBestPart = false
                    }
                }
                .buttonStyle(BottomIconStyle(isOn: findingBestPart))
                .disabled(findingBestPart)
                .accessibilityHint("Jumps to the loudest part of the song")
            }
        }
        .frame(height: 44)
    }
}

/// System volume slider with speaker icons, as in Apple Music.
struct VolumeRow: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.primary.opacity(0.6))
            SystemVolumeSlider()
                .frame(height: 24)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 15))
                .foregroundStyle(Color.primary.opacity(0.6))
        }
        .frame(height: 28)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Volume")
    }
}

private struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .label
        configure(view)
        // The internal slider is created lazily; style it once it exists too.
        DispatchQueue.main.async { configure(view) }
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) { configure(view) }

    /// Apple Music's thin track with a small pill thumb. The stock iOS 26
    /// slider thumb renders oversized inside MPVolumeView, so it is replaced.
    private func configure(_ view: MPVolumeView) {
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.minimumTrackTintColor = .label
        slider.maximumTrackTintColor = UIColor.label.withAlphaComponent(0.25)
        slider.setThumbImage(Self.thumb, for: .normal)
        slider.setThumbImage(Self.thumb, for: .highlighted)
    }

    private static let thumb: UIImage = {
        let size = CGSize(width: 28, height: 18)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill()
        }
    }()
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

    @Environment(AppServices.self) private var services
    @GestureState private var drag: Drag?
    @State private var releases = 0

    var body: some View {
        let player = services.player
        let duration = player.duration
        let position = drag?.target ?? min(max(0, player.position), duration)
        VStack(spacing: 6) {
            bar(position: position, duration: duration)
            HStack(spacing: 8) {
                Text(playbackTime(position))
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .allowsHitTesting(false)
                Group { if !services.settings.hideSongStatus { QualityLabel() } }.layoutPriority(1)
                Text(duration > 0 ? "-" + playbackTime(duration.rounded(.down) - position.rounded(.down)) : "--:--")
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .allowsHitTesting(false)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
            .frame(height: 20)
            if services.settings.statsForNerds {
                Text(nerdLine)
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(height: 14)
                    .accessibilityLabel("Stats for nerds: \(nerdLine)")
            }
        }
        // Bar (12) + spacing (6) + times/quality row (20): reserved whether or
        // not the quality chip has loaded yet, so controls never shift.
        .frame(height: services.settings.statsForNerds ? 58 : 38)
        .onChange(of: drag) { old, new in
            guard new == nil, let old, old.target != old.origin else { return }
            player.seek(to: old.target)
            releases += 1
        }
        .sensoryFeedback(.selection, trigger: releases)
    }

    private func bar(position: TimeInterval, duration: TimeInterval) -> some View {
        let player = services.player
        let fraction = duration > 0 ? position / duration : 0
        return GeometryReader { proxy in
            let width = proxy.size.width
            Capsule()
                .fill(.primary.opacity(0.22))
                .overlay(alignment: .leading) {
                    Rectangle().fill(.primary.opacity(drag == nil ? 0.85 : 1)).frame(width: width * fraction)
                        .modifier(SlowPulse(isOn: player.runningMix != nil && player.isPlaying && drag == nil))
                }
                .clipShape(.capsule)
                .frame(height: drag == nil ? 5 : 10)
                .frame(maxHeight: .infinity)
                .animation(.snappy, value: drag == nil)
                .contentShape(Rectangle().inset(by: -16))
                .gesture(
                    DragGesture(minimumDistance: 0).updating($drag) { value, state, _ in
                        guard duration > 0, width > 0 else { return }
                        let origin = state?.origin ?? position
                        let target = origin + Double(value.translation.width / width) * duration
                        state = Drag(origin: origin, target: min(max(0, target), duration))
                    }
                )
        }
        .frame(height: 12)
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

    private var nerdLine: String {
        let player = services.player
        var parts: [String] = []
        if let quality = player.streamQuality { parts.append(quality.detail) }
        if let provider = player.streamProvider { parts.append(provider) }
        parts.append("\(playbackTime(player.position))/\(playbackTime(player.duration))")
        parts.append("rate \(player.rate.formatted(.number.precision(.fractionLength(2))))x")
        if let index = player.currentIndex { parts.append("queue \(index + 1)/\(player.queue.count)") }
        return parts.joined(separator: " · ")
    }

    private func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

private struct QualityLabel: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDetail = false
    @State private var showsMix = LaunchOptions().screen == .mixDetail

    /// Fixed slot, loaded or not: invisible while the stream resolves
    /// (BitChord hides its badge until quality is known), so the chip
    /// appearing must not grow or shift the seek row.
    static let slotWidth: CGFloat = 112

    var body: some View {
        let mix = services.player.runningMix
        let quality = services.player.streamQuality
        ZStack {
            Color.clear
            if let mix {
                Button { showsMix = true } label: {
                    QualityChip(text: mix.name, symbol: "arrow.triangle.merge", isLossless: false)
                        .modifier(SlowPulse(isOn: services.player.isPlaying))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows how the songs are mixed")
                .transition(chipTransition)
            } else if let quality {
                Button { showsDetail = true } label: {
                    QualityChip(text: quality.bitChordBadge, symbol: "waveform", isLossless: quality.isLossless)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the quality passport")
                .transition(chipTransition)
                // A new tier (next song, fallback) springs in again.
                .id(quality.bitChordBadge)
            }
            // No quality yet: nothing. No placeholder, no dots.
        }
        .frame(width: Self.slotWidth, height: 20)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.72),
                   value: quality?.bitChordBadge)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.72),
                   value: mix == nil)
        .sheet(isPresented: $showsMix) { MixSheet() }
        .sheet(isPresented: $showsDetail) { QualityPassportView() }
    }

    private var chipTransition: AnyTransition {
        reduceMotion ? .opacity
            : .scale(scale: 0.72).combined(with: .opacity)
                .combined(with: .offset(y: 4))
    }
}

/// BitChord-style quality pill: glass capsule (its `.np-pill-row` /
/// `.badge`), bold letterspaced uppercase tier + sample rate, e.g.
/// "HI-RES 96k". Animates in with a spring, a one-shot shimmer sweep,
/// and a brief accent pulse on the border for lossless tiers.
private struct QualityChip: View {
    let text: String
    let symbol: String
    let isLossless: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmer: CGFloat = -1
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11, weight: .bold))
                .tracking(0.44)
                .textCase(.uppercase)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(Color.primary.opacity(0.88))
        .padding(.horizontal, 9)
        .frame(height: 20)
        .background(.primary.opacity(0.10), in: .capsule)
        .overlay {
            Capsule().strokeBorder(
                isLossless && pulse ? Color.waveAccent.opacity(0.85) : Color.primary.opacity(0.22),
                lineWidth: isLossless && pulse ? 1.4 : 0.8
            )
        }
        .overlay {
            // One shimmer sweep across the pill as it lands.
            if !reduceMotion {
                GeometryReader { proxy in
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.35), .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: proxy.size.width * 0.55)
                    .offset(x: shimmer * proxy.size.width)
                }
                .clipShape(.capsule)
                .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle().inset(by: -12))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.75).delay(0.08)) { shimmer = 1.15 }
            if isLossless {
                withAnimation(.easeInOut(duration: 0.32).repeatCount(3, autoreverses: true)) { pulse = true }
            }
        }
    }
}

extension StreamQuality {
    /// For large text, for example "Hi-Res".
    var shortLabel: String { badge == "Hi-Res Lossless" ? "Hi-Res" : badge }

    /// BitChord player badge text: short uppercase tier plus sample rate,
    /// for example "HI-RES 96k", "LOSSLESS 48k", "AAC".
    var bitChordBadge: String {
        let tier: String
        if isAtmos { tier = "ATMOS" }
        else if badge == "Hi-Res Lossless" { tier = "HI-RES" }
        else { tier = badge.uppercased() }
        guard isLossless, let sampleRate, sampleRate > 0 else { return tier }
        let khz = (sampleRate / 100).rounded() / 10
        return tier + " " + khz.formatted(.number.precision(.fractionLength(0...1))) + "k"
    }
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

/// Independent pitch shift, in semitones; tempo is SpeedPicker's job.
struct PitchPicker: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let pitch = Binding { services.settings.pitchSemitones } set: { services.settings.pitchSemitones = $0 }
        Picker("Pitch", systemImage: "music.note", selection: pitch) {
            ForEach(Array(stride(from: -12.0, through: 12.0, by: 1.0)), id: \.self) { semitones in
                Text(semitones == 0 ? "Original" : "\(semitones > 0 ? "+" : "")\(Int(semitones))").tag(semitones)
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

// MARK: - Download button with on-button progress

/// The player's download button: progress lives on the button itself —
/// a ring around the percent while downloading, a check when done.
/// Tap while queued/downloading cancels; tap when done offers removal.
struct DownloadProgressButton: View {
    let track: Track

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var taps = 0
    @State private var justFinished = false

    var body: some View {
        let state = services.downloads.state(for: track.id)
        Group {
            if case .done = state {
                Menu {
                    Button("Remove Download", systemImage: "trash", role: .destructive) {
                        services.downloads.remove(track.id)
                    }
                } label: {
                    face(state)
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .focusEffectDisabled()
                .accessibilityLabel("Downloaded")
                .accessibilityHint("Options to remove the download")
            } else {
                Button {
                    taps += 1
                    switch state {
                    case nil, .failed: services.downloads.download([track])
                    case .queued, .downloading: services.downloads.remove(track.id)
                    case .done: break
                    }
                } label: {
                    face(state)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(state))
                .accessibilityValue(value(state))
                .accessibilityHint(hint(state))
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .onChange(of: isDone(state)) { _, done in
            guard done else { justFinished = false; return }
            // Tick is a completion confirmation only: show briefly, then fade
            // to the subtle downloaded state.
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7)) { justFinished = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { justFinished = false }
            }
        }
        .onChange(of: track.id) { justFinished = false }
    }

    private func isDone(_ state: DownloadItem.State?) -> Bool {
        if case .done = state { true } else { false }
    }

    private func label(_ state: DownloadItem.State?) -> String {
        switch state {
        case nil: "Download"
        case .queued: "Download Queued"
        case .downloading: "Downloading"
        case .done: "Downloaded"
        case .failed: "Download Failed, Retry"
        }
    }

    private func value(_ state: DownloadItem.State?) -> String {
        if case .downloading(let fraction) = state {
            return "\(Int((fraction * 100).rounded())) percent"
        }
        return ""
    }

    private func hint(_ state: DownloadItem.State?) -> String {
        switch state {
        case .queued, .downloading: "Tap to cancel the download"
        case .failed: "Tap to try again"
        default: "Downloads this song for offline listening"
        }
    }

    @ViewBuilder
    private func face(_ state: DownloadItem.State?) -> some View {
        ZStack {
            Circle().fill(Color.primary.opacity(0.10))
            switch state {
            case nil:
                Image(systemName: "arrow.down")
                    .font(.system(size: 17, weight: .semibold))
            case .queued:
                ring(fraction: 0.08, spinning: true)
                Image(systemName: "clock")
                    .font(.system(size: 13, weight: .semibold))
            case .downloading(let fraction):
                ring(fraction: fraction, spinning: false)
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy, value: fraction)
            case .done:
                if justFinished {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.waveAccent)
                        .scaleEffect(reduceMotion ? 1 : 1.15)
                        .transition(.opacity.combined(with: .scale(scale: 0.7)))
                    Circle().strokeBorder(Color.waveAccent.opacity(0.55), lineWidth: 1.6)
                        .transition(.opacity)
                } else {
                    // Downloaded, quietly: no tick. Tap still opens Remove Download.
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.45))
                        .transition(.opacity)
                }
            case .failed:
                Image(systemName: "exclamationmark.arrow.circlepath")
                    .font(.system(size: 16, weight: .semibold))
            }
        }
        .foregroundStyle(Color.primary)
        .frame(width: 44, height: 44)
        .contentShape(.circle)
        .clipShape(.circle)
    }

    private func ring(fraction: Double, spinning: Bool) -> some View {
        DownloadRing(fraction: fraction, spinning: spinning)
            .frame(width: 38, height: 38)
    }
}

/// Progress ring for the download button; spins while queued.
private struct DownloadRing: View {
    let fraction: Double
    let spinning: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle: Double = 0

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.16), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.02, min(1, fraction)))
                .stroke(Color.waveAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90 + angle))
                .animation(reduceMotion ? nil : .snappy, value: fraction)
        }
        .onAppear {
            guard spinning, !reduceMotion else { return }
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { angle = 360 }
        }
        .accessibilityHidden(true)
    }
}
