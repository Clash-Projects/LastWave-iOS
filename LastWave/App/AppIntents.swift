import AppIntents

/// Siri / Shortcuts intents (app target only; widget intents live in Shared).
/// Ideas adapted from K007-K/BitChord (GPL-3.0); code written for LastWave.

struct PlayLikedSongsIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Liked Songs"
    static let description = IntentDescription("Plays your Liked Songs in LastWave.")

    func perform() async throws -> some IntentResult {
        await PlaybackCommandRouter.handler?(.playLiked)
        return .result()
    }
}

struct OpenWrappedIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Wrapped"
    static let description = IntentDescription("Opens your listening Wrapped in LastWave.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            PlaybackCommandRouter.pendingWrapped = true
            NotificationCenter.default.post(name: .lastWaveOpenWrapped, object: nil)
        }
        return .result()
    }
}

struct LastWaveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayLikedSongsIntent(),
            phrases: [
                "Play my liked songs in \(.applicationName)",
                "Play liked songs with \(.applicationName)",
            ],
            shortTitle: "Play Liked Songs",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: TogglePlaybackIntent(),
            phrases: [
                "Play or pause \(.applicationName)",
                "Pause \(.applicationName)",
            ],
            shortTitle: "Play or Pause",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "Next song in \(.applicationName)",
                "Skip this song in \(.applicationName)",
            ],
            shortTitle: "Next Song",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: OpenWrappedIntent(),
            phrases: [
                "Open my Wrapped in \(.applicationName)",
                "Show Wrapped in \(.applicationName)",
            ],
            shortTitle: "Open Wrapped",
            systemImageName: "sparkles"
        )
    }
}
