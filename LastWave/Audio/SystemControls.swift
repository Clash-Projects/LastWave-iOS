import AVFoundation
import MediaPlayer
import UIKit

/// The lock screen, Control Center, AirPods and the audio session. Lives as long as the app.
@MainActor
final class SystemControls {
    enum Command: Sendable {
        case play, pause, toggle, next, previous, like
        case seek(TimeInterval)
    }

    enum SessionEvent: Sendable {
        case interrupted
        case interruptionEnded(shouldResume: Bool)
        case outputRemoved
        case outputChanged
        case servicesReset
        case enteredBackground, enteringForeground
    }

    struct Status {
        var track: Track
        var position: TimeInterval
        var duration: TimeInterval
        /// Zero while nothing is heard.
        var rate: Float
        var defaultRate: Float
        var isLiked: Bool
        var hasNext: Bool
    }

    /// Name of the connected headphones; nil on speakers.
    static var headphones: String? {
        let ports: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothLE, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.first { ports.contains($0.portType) }?.portName
    }

    private let commands: [MPRemoteCommand]
    private var isSessionActive = false
    private var silence: AVAudioPlayer?
    private var artwork: (url: URL, trackID: Track.ID, image: MPMediaItemArtwork)?
    private var artworkTask: Task<Void, Never>?
    private var artworkURL: URL?
    private var shown: Status?

    init(onCommand: @escaping @MainActor @Sendable (Command) -> Void, onEvent: @escaping @MainActor @Sendable (SessionEvent) -> Void) {
        let center = MPRemoteCommandCenter.shared()
        let simple: [(MPRemoteCommand, Command)] = [
            (center.playCommand, .play), (center.pauseCommand, .pause), (center.togglePlayPauseCommand, .toggle),
            (center.nextTrackCommand, .next), (center.previousTrackCommand, .previous), (center.likeCommand, .like),
        ]
        commands = simple.map { $0.0 } + [center.changePlaybackPositionCommand]
        // The system may call these off the main thread, so they must not inherit this type's isolation.
        for (remote, command) in simple {
            remote.addTarget { @Sendable _ in
                Task { await onCommand(command) }
                return .success
            }
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { await onCommand(.seek(position)) }
            return .success
        }
        center.likeCommand.localizedTitle = "Like"

        func observe(_ name: Notification.Name, read: @escaping @Sendable (Notification) -> SessionEvent?) {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { @Sendable note in
                guard let event = read(note) else { return }
                MainActor.assumeIsolated { onEvent(event) }
            }
        }
        observe(AVAudioSession.interruptionNotification) { Self.interruption($0) }
        observe(AVAudioSession.routeChangeNotification) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            return reason == .oldDeviceUnavailable ? .outputRemoved : .outputChanged
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { _ in .servicesReset }
        observe(UIApplication.didEnterBackgroundNotification) { _ in .enteredBackground }
        observe(UIApplication.willEnterForegroundNotification) { _ in .enteringForeground }
        clear()
    }

    nonisolated static func interruption(_ note: Notification) -> SessionEvent? {
        guard let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:)) else { return nil }
        guard type == .ended else { return .interrupted }
        let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        return .interruptionEnded(shouldResume: options.contains(.shouldResume))
    }

    /// Called right before sound starts, so opening the app never stops another app's music.
    /// False when the system refuses, during a phone call for example.
    func activateSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        // Listening to the microphone leaves another category behind.
        guard !isSessionActive || session.category != .playback else { return true }
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
            isSessionActive = true
            return true
        } catch {
            return false
        }
    }

    /// An app that is silent in the background gets frozen, so this plays silence. After 15 minutes the battery matters more.
    func keepAwake(_ isOn: Bool) {
        guard isOn else {
            silence?.stop()
            return silence = nil
        }
        guard silence?.isPlaying != true else { return }
        if !isSessionActive {
            // Nothing of ours was playing, so another app's sound must go on.
            let session = AVAudioSession.sharedInstance()
            guard (try? session.setCategory(.playback, options: .mixWithOthers)) != nil, (try? session.setActive(true)) != nil else { return }
        }
        silence = try? AVAudioPlayer(data: Self.silentSecond)
        silence?.numberOfLoops = 15 * 60
        silence?.play()
    }

    /// One second as a WAV file: 8,000 samples of 16 bits, all zero.
    static let silentSecond: Data = {
        func bytes(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(value >> ($0 * 8) & 0xFF) } }
        let length = 16_000
        var file = Array("RIFF".utf8) + bytes(36 + length, 4) + Array("WAVEfmt ".utf8) + bytes(16, 4)
        file += bytes(1, 2) + bytes(1, 2) + bytes(8_000, 4) + bytes(16_000, 4) + bytes(2, 2) + bytes(16, 2)
        file += Array("data".utf8) + bytes(length, 4) + [UInt8](repeating: 0, count: length)
        return Data(file)
    }()

    func sessionWasLost() { isSessionActive = false }

    func endSession() {
        guard isSessionActive else { return }
        isSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func clear() {
        shown = nil
        artworkTask?.cancel()
        artworkURL = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        for command in commands { command.isEnabled = false }
    }

    func show(_ status: Status) {
        shown = status
        let center = MPRemoteCommandCenter.shared()
        for command in commands { command.isEnabled = true }
        center.nextTrackCommand.isEnabled = status.hasNext
        center.changePlaybackPositionCommand.isEnabled = status.duration > 0
        center.likeCommand.isActive = status.isLiked
        loadArtwork(of: status.track)
        publish()
    }

    private func publish() {
        guard let shown else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: shown.track.title,
            MPMediaItemPropertyArtist: shown.track.artistLine,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: shown.position,
            MPNowPlayingInfoPropertyPlaybackRate: shown.rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: shown.defaultRate,
        ]
        if let album = shown.track.album?.title { info[MPMediaItemPropertyAlbumTitle] = album }
        if shown.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = shown.duration }
        // A song keeps its first cover until a better one has arrived.
        if let artwork, artwork.url == shown.track.artworkURL || artwork.trackID == shown.track.id { info[MPMediaItemPropertyArtwork] = artwork.image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = shown.rate > 0 ? .playing : .paused
    }

    private func loadArtwork(of track: Track) {
        let url = track.artworkURL
        guard url != artworkURL else { return }
        artworkURL = url
        artworkTask?.cancel()
        guard let url, artwork?.url != url else { return }
        artworkTask = Task {
            // The network is often away for a moment when a song starts in the background.
            for pause in [0, 2, 8, 30] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled else { return }
                guard let image = await ArtworkLoader.shared.image(for: url, side: 420) else { continue }
                guard !Task.isCancelled else { return }
                // A wide picture would stand between black bars.
                let square = image.size.width == image.size.height ? image : UIImage(data: SharedArtwork(image, for: track.id).jpeg) ?? image
                artwork = (url, track.id, Self.artwork(square))
                return publish()
            }
        }
    }

    /// Nonisolated because the system asks for the image on its own queue.
    private nonisolated static func artwork(_ image: UIImage) -> sending MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }
}
