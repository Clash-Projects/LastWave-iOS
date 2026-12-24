import Testing
@testable import LastWave

struct EqualizerCurveTests {
    @Test func everyPresetIsRecognisedAndInRange() {
        for preset in EqualizerPreset.all {
            #expect(EqualizerPreset.matching(preset.gains) == preset)
            #expect(preset.gains.count == EqualizerSettings.frequencies.count)
            #expect(preset.gains.allSatisfy(EqualizerSettings.gainRange.contains))
        }
    }

    @Test func changedGainsMatchNothing() {
        var gains = EqualizerPreset.all[1].gains
        gains[0] += 0.01
        #expect(EqualizerPreset.matching(gains)?.name == "Bass Boost")
        gains[0] += 0.5
        #expect(EqualizerPreset.matching(gains) == nil)
        #expect(EqualizerPreset.matching([0]) == nil)
    }

    @Test func curvePassesThroughEveryBandWithoutOvershoot() throws {
        let gains = [-12.0, 12, 12, -3, 0, 0.5, 6, -12, 12, 0]
        let curve = responseCurve(gains)
        for (frequency, gain) in zip(EqualizerSettings.frequencies, gains) {
            let point = try #require(curve.first { abs($0.frequency - frequency) < 0.001 })
            #expect(abs(point.gain - gain) < 1e-9)
        }
        for index in gains.indices.dropLast() {
            let bounds = min(gains[index], gains[index + 1]) - 1e-9 ... max(gains[index], gains[index + 1]) + 1e-9
            let between = curve.filter { $0.frequency >= EqualizerSettings.frequencies[index] && $0.frequency < EqualizerSettings.frequencies[index + 1] }
            #expect(!between.isEmpty)
            #expect(between.allSatisfy { bounds.contains($0.gain) })
        }
        #expect(zip(curve, curve.dropFirst()).allSatisfy { $0.frequency < $1.frequency })
        #expect(curve.first?.frequency == 20 && curve.last?.frequency == 20_000)
        #expect(responseCurve([1, 2]).isEmpty)
    }

    @Test func dragsStayInRangeAndCatchAtZero() {
        #expect(draggedGain(40) == 12)
        #expect(draggedGain(-40) == -12)
        #expect(draggedGain(0.4) == 0)
        #expect(draggedGain(-0.44) == 0)
        #expect(draggedGain(2.34) == 2.3)
    }

    @Test func stepsLandOnHalves() {
        #expect(steppedGain(0, up: true) == 0.5)
        #expect(steppedGain(0, up: false) == -0.5)
        #expect(steppedGain(2.3, up: true) == 2.5)
        #expect(steppedGain(2.3, up: false) == 2)
        #expect(steppedGain(12, up: true) == 12)
        #expect(steppedGain(-12, up: false) == -12)
    }

    @Test func messagesNeverShowAnAddress() {
        #expect(hidingAddresses(in: "No answer from https://a.example/token/manifest.json today") == "No answer from that address today")
        #expect(hidingAddresses(in: "Can't reach a.example/token", typed: " a.example/token\n") == "Can't reach that address")
        #expect(hidingAddresses(in: "No connection") == "No connection")
    }
}
