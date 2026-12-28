import AppIntents

// Compiled into both targets. `AudioPlaybackIntent` makes the system run `perform()` in the app's process,
// where the handler is registered, even when the button was tapped in a widget.

enum PlaybackCommand: Sendable {
    case togglePlayPause, next, previous, toggleLike, playLiked, openWrapped
}

extension Notification.Name {
    static let lastWaveOpenWrapped = Notification.Name("LastWaveOpenWrapped")
}

@MainActor
enum PlaybackCommandRouter {
    /// Set when Wrapped was asked for before the shell existed (Siri cold launch).
    static var pendingWrapped = false
    /// Set once by the app at launch. Returns after the command has taken effect.
    static var handler: (@MainActor @Sendable (PlaybackCommand) async -> Void)?
}

struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"

    func perform() async throws -> some IntentResult {
        await PlaybackCommandRouter.handler?(.togglePlayPause)
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next Song"

    func perform() async throws -> some IntentResult {
        await PlaybackCommandRouter.handler?(.next)
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Previous Song"

    func perform() async throws -> some IntentResult {
        await PlaybackCommandRouter.handler?(.previous)
        return .result()
    }
}

struct ToggleLikeIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Like Song"

    func perform() async throws -> some IntentResult {
        await PlaybackCommandRouter.handler?(.toggleLike)
        return .result()
    }
}
