import SwiftUI
import Testing
import UIKit
@testable import LastWave

@MainActor
struct RenderTests {
    @Test func render() async throws {
        let shots: [(String, CGSize, UIUserInterfaceStyle, UIContentSizeCategory)] = [
            ("pro-dark", CGSize(width: 402, height: 2_300), .dark, .large),
            ("pro-light", CGSize(width: 402, height: 2_300), .light, .large),
            ("se-dark", CGSize(width: 320, height: 2_300), .dark, .large),
            ("ax2-light", CGSize(width: 375, height: 4_200), .light, .accessibilityLarge),
            ("ipad-light", CGSize(width: 1_194, height: 2_300), .light, .large),
        ]
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (name, size, style, text) in shots {
            let host = UIHostingController(rootView: StatsView().environment(AppServices.demo()).environment(Navigator()))
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = style
            window.traitOverrides.preferredContentSizeCategory = text
            window.rootViewController = host
            window.isHidden = false
            try await Task.sleep(for: .seconds(4))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.5
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let data = try #require(image.jpegData(compressionQuality: 0.6)).base64EncodedString()
            var rest = Substring(data)
            while !rest.isEmpty {
                print("SHOT \(name) \(rest.prefix(3_000))")
                rest = rest.dropFirst(3_000)
            }
            window.isHidden = true
        }
        Issue.record("Only here to keep the log")
    }
}
