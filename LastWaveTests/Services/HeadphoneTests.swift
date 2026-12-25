import Foundation
import Testing
@testable import LastWave

private let index = """
# Index
- [Apple AirPods Pro](./crinacle/711%20in-ear/Apple%20AirPods%20Pro) by crinacle on 711
- [Apple AirPods Pro 2 (51dB + ANC)](./crinacle/711%20in-ear/Apple%20AirPods%20Pro%202%20(51dB%20+%20ANC)) by crinacle on 711
- [Sennheiser HD 600](./oratory1990/over-ear/Sennheiser%20HD%20600) by oratory1990
broken line
"""

struct HeadphoneTests {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func findsAndReadsProfiles() async throws {
        let server = ServiceStub { request in
            let path = try #require(request.url).path(percentEncoded: false)
            if path.hasSuffix("results/INDEX.md") { return .init(body: index) }
            guard path.hasSuffix("oratory1990/over-ear/Sennheiser HD 600/Sennheiser HD 600 ParametricEQ.txt") else { return .init(status: 404) }
            return .init(body: "Preamp: -6.3 dB\nFilter 1: ON LSC Fc 105 Hz Gain 6.5 dB Q 0.70\nFilter 2: ON PK Fc 8445 Hz Gain -3.3 dB Q 1.61\n")
        }
        let catalog = HeadphoneCatalog(fetch: server.fetch, file: file)
        #expect(try await catalog.models(matching: "airpods pro").map(\.name) == ["Apple AirPods Pro", "Apple AirPods Pro 2 (51dB + ANC)"])
        #expect(try await catalog.models(matching: "  ").isEmpty)
        let model = try #require(try await catalog.models(matching: "hd 600").first)
        #expect(model.source == "oratory1990")
        let profile = try await catalog.profile(of: model)
        #expect(profile.preamp == -6.3)
        #expect(profile.filters == [
            SoundFilter(shape: .lowShelf, frequency: 105, gain: 6.5, quality: 0.7), SoundFilter(shape: .peak, frequency: 8_445, gain: -3.3, quality: 1.61),
        ])
        #expect(server.requests(to: "INDEX.md").count == 1)

        // The list on disk serves the next launch.
        let offline = HeadphoneCatalog(fetch: { _ in throw URLError(.notConnectedToInternet) }, file: file)
        #expect(try await offline.models(matching: "sennheiser").count == 1)
    }

    @Test func unknownFiltersAreNotLeftOut() {
        let model = HeadphoneModel(name: "", source: "", path: "")
        #expect(HeadphoneCatalog.profile(of: model, from: "Preamp: -1 dB\nFilter 1: ON XYZ Fc 10 Hz Gain 1 dB Q 1") == nil)
        #expect(HeadphoneCatalog.profile(of: model, from: "Not found") == nil)
    }
}
