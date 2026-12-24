import SwiftUI

struct RootView: View {
    let initialScreen: LaunchOptions.Screen?
    @State private var navigator = Navigator()

    var body: some View {
        NavigationStack(path: navigator.path(for: .home)) {
            HomeView().routeDestinations()
        }
        .environment(navigator)
    }
}
