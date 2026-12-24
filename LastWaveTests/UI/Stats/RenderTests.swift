import SwiftUI
import Testing
import UIKit
@testable import LastWave

@MainActor
struct RenderTests {
    private func shoot(_ name: String, _ view: some View, _ size: CGSize, _ style: UIUserInterfaceStyle, _ text: UIContentSizeCategory = .large, services: AppServices = .demo()) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIHostingController(rootView: view.environment(services).environment(Navigator()))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = style
        window.traitOverrides.preferredContentSizeCategory = text
        window.rootViewController = host
        window.isHidden = false
        try await Task.sleep(for: .seconds(3))
        func scrollView(in view: UIView) -> UIScrollView? {
            view as? UIScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        let scroll = scrollView(in: host.view)
        for page in 0..<4 {
            let top = CGFloat(page) * (size.height - 100)
            if page > 0 {
                guard let scroll, top < scroll.contentSize.height else { break }
                scroll.contentOffset.y = top
                try await Task.sleep(for: .seconds(1))
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.5
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            var rest = Substring(try #require(image.jpegData(compressionQuality: 0.6)).base64EncodedString())
            while !rest.isEmpty {
                print("SHOT \(name)-\(page) \(rest.prefix(3_000))")
                rest = rest.dropFirst(3_000)
            }
        }
        window.isHidden = true
    }

    private func cards(_ listens: [Listen], _ range: StatsRange, isComplete: Bool = true) -> some View {
        let stats = ListeningStats(listens, range: range, calendar: .current, now: .now)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HeroCard(stats: stats, isComplete: isComplete)
                TimelineCard(stats: stats)
                HoursCard(stats: stats)
                RecordsSection(stats: stats)
                TopSection(stats: stats)
            }
            .padding(20)
        }
        .background(Color.waveBackground)
    }

    @Test func render() async throws {
        let listens = try await DemoListens().history(from: .local, since: .distantPast, refresh: false).listens
        let phone = CGSize(width: 375, height: 1_400)
        try await shoot("ax2", StatsView(), phone, .light, .accessibilityLarge)
        try await shoot("pro", StatsView(), CGSize(width: 402, height: 2_300), .dark)
        try await shoot("today", cards(listens, .today), phone, .light)
        try await shoot("week", cards(listens.map { var copy = $0; copy.duration = 0; copy.trackID = nil; return copy }, .week, isComplete: false), phone, .dark)
        try await shoot("year", cards(listens.enumerated().map { var copy = $1; if $0 % 9 == 0 { copy.duration = 0 }; return copy }, .year), phone, .light)
        func services(_ answer: Result<ListenHistory, any Error>) -> AppServices {
            let demo = AppServices.demo()
            let fake = StatsModelTests.FakeListens()
            fake.answer = answer
            return AppServices(
                settings: demo.settings, catalog: demo.catalog, lyrics: demo.lyrics, player: demo.player, library: demo.library,
                downloads: demo.downloads, addons: demo.addons, listens: fake, scrobbler: demo.scrobbler
            )
        }
        let short = CGSize(width: 375, height: 760)
        try await shoot("empty", StatsView(), short, .light, services: services(.success(ListenHistory(listens: []))))
        try await shoot("failed", StatsView(), short, .dark, services: services(.failure(LastWaveError.http(status: 503))))
        try await shoot("saved", StatsView(), short, .dark, services: services(.success(ListenHistory(listens: listens, isComplete: false, savedAt: .now))))
        try await shoot("axday", cards(listens, .today), short, .dark, .accessibilityLarge)
        Issue.record("Only here to keep the log")
    }
}
