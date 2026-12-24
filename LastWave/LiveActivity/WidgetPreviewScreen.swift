import SwiftUI

/// Shows the widget and Live Activity views inside the app, so CI can photograph them.
struct WidgetPreviewScreen: View {
    enum Content { case widgets, liveActivity }

    let content: Content

    var body: some View { Text("Widgets") }
}
