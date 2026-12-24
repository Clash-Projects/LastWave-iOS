import SwiftUI

struct RootView: View {
    let initialScreen: LaunchOptions.Screen?
    @Environment(AppServices.self) private var services

    var body: some View {
        Text(services.player.current?.title ?? "LastWave")
    }
}
