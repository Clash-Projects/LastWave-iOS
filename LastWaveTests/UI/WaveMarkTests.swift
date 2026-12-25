import SwiftUI
import Testing
@testable import LastWave

struct WaveMarkTests {
    @Test(arguments: [CGRect(x: 10, y: 20, width: 40, height: 44), CGRect(x: 0, y: 0, width: 200, height: 50)])
    func theLinesFillTheirFrameFromTheMiddle(frame: CGRect) {
        let lines = WaveMark().path(in: frame).boundingRect
        #expect(frame.insetBy(dx: -0.01, dy: -0.01).contains(lines))
        #expect(abs(lines.midX - frame.midX) < 0.01 && abs(lines.midY - frame.midY) < 0.01)
        #expect(abs(lines.width / lines.height - WaveMark.ratio) < 0.001)
    }

    /// iOS refuses to switch to an icon that the build left out.
    @Test func everyIconIsInTheApp() throws {
        let icons = try #require(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any])
        let alternates = try #require(icons["CFBundleAlternateIcons"] as? [String: Any])
        #expect(Set(alternates.keys) == Set(AppIcon.allCases.compactMap(\.alternateName)))
        #expect(icons["CFBundlePrimaryIcon"] != nil)
    }
}
