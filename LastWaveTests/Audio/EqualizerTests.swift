import AVFoundation
import Testing
@testable import LastWave

struct EqualizerTests {
    /// Plays a sine through the processor and returns the second channel, skipping the filters' settling time.
    private func run(
        _ settings: EqualizerSettings, trackGain: Double = 0, frequency: Double,
        amplitude: Float = 0.05, sampleRate: Double = 48_000, interleaved: Bool = false
    ) throws -> (input: [Float], output: [Float]) {
        let control = EqualizerControl()
        control.set(settings, trackGain: trackGain)
        var processor = EqualizerProcessor(control: control, sampleRate: sampleRate, channels: 2)
        defer { processor.deallocate() }
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: interleaved))
        let frames = 1_024
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let step = interleaved ? 2 : 1
        let left = try #require(list[0].mData?.assumingMemoryBound(to: Float.self))
        let right = interleaved ? left + 1 : try #require(list[1].mData?.assumingMemoryBound(to: Float.self))
        var input: [Float] = []
        var output: [Float] = []
        for round in 0..<60 {
            for frame in 0..<frames {
                let phase = 2 * Double.pi * frequency * Double(round * frames + frame) / sampleRate
                let sample = amplitude * Float(sin(phase))
                left[frame * step] = sample
                right[frame * step] = sample
                if round >= 20 { input.append(sample) }
            }
            processor.process(list, frames: frames)
            if round >= 20 { for frame in 0..<frames { output.append(right[frame * step]) } }
        }
        return (input, output)
    }

    private func gain(_ result: (input: [Float], output: [Float])) -> Double {
        func power(_ samples: [Float]) -> Double { samples.reduce(0.0) { $0 + Double($1 * $1) } }
        return 10 * log10(power(result.output) / power(result.input))
    }

    @Test(arguments: [0, 3, 5, 9], [-12.0, 6.0, 12.0])
    func eachBandReachesItsGain(band: Int, wanted: Double) throws {
        var settings = EqualizerSettings()
        settings.isEnabled = true
        settings.gains[band] = wanted
        let centre = EqualizerSettings.frequencies[band]
        #expect(abs(gain(try run(settings, frequency: centre)) - wanted) < 0.1)
        #expect(abs(gain(try run(settings, frequency: centre, interleaved: true)) - wanted) < 0.1)
        // Three octaves away hardly anything changes.
        let far = band < 5 ? centre * 8 : centre / 8
        #expect(abs(gain(try run(settings, frequency: far))) < 0.7)
    }

    @Test func flatOrSwitchedOffLeavesSamplesAlone() throws {
        var settings = EqualizerSettings()
        settings.gains = settings.gains.map { _ in 9 }
        let result = try run(settings, frequency: 440, amplitude: 1)
        #expect(result.output == result.input)
    }

    @Test func trackGainAndPreampAdd() throws {
        var settings = EqualizerSettings()
        settings.isEnabled = true
        settings.preamp = -4
        #expect(abs(gain(try run(settings, trackGain: -3, frequency: 1_000)) + 7) < 0.05)
        settings.isEnabled = false
        #expect(abs(gain(try run(settings, trackGain: -3, frequency: 1_000)) + 3) < 0.05)
    }

    @Test func neverClips() throws {
        var settings = EqualizerSettings()
        settings.isEnabled = true
        settings.gains = settings.gains.map { _ in 12 }
        settings.preamp = 12
        let output = try run(settings, frequency: 1_000, amplitude: 1).output
        #expect(output.allSatisfy { abs($0) <= 1 })
        #expect(EqualizerProcessor.limit(-0.9) == -0.9)
        #expect(EqualizerProcessor.limit(.nan) == 0)
        #expect(EqualizerProcessor.limit(.infinity) == 0)
    }

    @Test func bandsAboveTheSampleRateStayFlat() throws {
        var settings = EqualizerSettings()
        settings.isEnabled = true
        settings.gains[9] = 12
        #expect(abs(gain(try run(settings, frequency: 5_000, sampleRate: 22_050))) < 0.01)
    }

    /// Runs a real tap over decoded music, which the unit tests above cannot show.
    @Test func tapChangesDecodedSound() async throws {
        let asset = AVURLAsset(url: try Fixture.url("aac-clear"))
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        func power(_ mix: AVAudioMix?) throws -> Double {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            output.audioMix = mix
            reader.add(output)
            #expect(reader.startReading())
            var total = 0.0
            while let block = output.copyNextSampleBuffer()?.dataBuffer {
                try block.dataBytes().withUnsafeBytes { bytes in
                    for sample in bytes.bindMemory(to: Int16.self) { total += Double(sample) * Double(sample) }
                }
            }
            #expect(reader.status == .completed)
            return total
        }
        let control = EqualizerControl()
        control.set(EqualizerSettings(), trackGain: -6)
        let mix = try #require(control.audioMix(for: track))
        #expect(abs(10 * log10(try power(mix) / power(nil)) + 6) < 0.1)
    }
}
