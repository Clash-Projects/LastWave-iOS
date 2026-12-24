import AVKit
import MediaPlayer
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

// MARK: - Transport

struct TransportButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let size: CGFloat
    var isBusy = false
    let action: () -> Void

    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .animation(.snappy, value: symbol)
                .opacity(isBusy ? 0 : 1)
                .overlay { if isBusy { ProgressView().controlSize(size > 30 ? .large : .regular) } }
                .frame(minWidth: Metrics.minTapTarget, maxWidth: .infinity, minHeight: Metrics.minTapTarget)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(Text(title))
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

struct PlayPauseButton: View {
    let size: CGFloat

    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        TransportButton(
            title: player.looksPlaying ? "Pause" : "Play",
            symbol: player.looksPlaying ? "pause.fill" : "play.fill",
            size: size,
            isBusy: player.state == .loading
        ) { player.togglePlayPause() }
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.88 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

struct TransportRow: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        HStack(spacing: 0) {
            TransportButton(title: "Previous", symbol: "backward.fill", size: 32) { services.player.previous() }
            PlayPauseButton(size: 44)
            TransportButton(title: "Next", symbol: "forward.fill", size: 32) { services.player.next() }
        }
        .frame(height: 64)
    }
}

// MARK: - Scrubber

/// The only control that reads `position`, so nothing else redraws as the song moves.
struct Scrubber: View {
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
                QualityBadge()
                Text(duration > 0 ? "-" + playbackTime(duration.rounded(.down) - position.rounded(.down)) : "--:--")
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .allowsHitTesting(false)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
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
                .fill(.white.opacity(0.25))
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(.white.opacity(drag == nil ? 0.85 : 1))
                        .frame(width: width * fraction)
                }
                .clipShape(.capsule)
                .frame(height: drag == nil ? 7 : 12)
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

    private func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

private struct QualityBadge: View {
    @Environment(AppServices.self) private var services
    @State private var showsDetail = false

    var body: some View {
        if let quality = services.player.streamQuality {
            Button { showsDetail = true } label: {
                Text(quality.badge)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.14), in: .rect(cornerRadius: 5, style: .continuous))
                    .contentShape(Rectangle().inset(by: -13))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows audio details")
            .popover(isPresented: $showsDetail) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(quality.badge).font(.headline)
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

// MARK: - Volume and AirPlay

struct VolumeRow: View {
    /// The simulator has no volume slider.
    private static let isDemo = LaunchOptions().isDemo

    var body: some View {
        HStack(spacing: 10) {
            if !Self.isDemo {
                Image(systemName: "speaker.fill").accessibilityHidden(true)
                VolumeSlider()
                Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
            }
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.7))
        .frame(maxWidth: .infinity)
        .frame(height: 34)
    }
}

private struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView()
        // Deprecated without a replacement that hides it; the AirPlay button is in the row below.
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MPVolumeView, context: Context) -> CGSize? {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: 34)).height)
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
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
