import SwiftUI

@main
struct LastWaveApp: App {
    private let options: LaunchOptions
    @State private var services: AppServices
    @AppStorage(AccentTheme.defaultsKey) private var accentTheme = AccentTheme.neutral.rawValue

    init() {
        let options = LaunchOptions()
        self.options = options
        _services = State(initialValue: AppServices.make(for: options))
    }

    var body: some Scene {
        WindowGroup {
            RootView(initialScreen: options.screen)
                .environment(services)
                .preferredColorScheme(services.settings.appearance.colorScheme)
                .tint(Color.waveAccent)
        }
    }
}
