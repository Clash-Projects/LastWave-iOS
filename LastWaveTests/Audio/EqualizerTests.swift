import AVFoundation
import Testing
@testable import LastWave

struct EqualizerTests {
    /// Plays a sine through the processor and returns the second channel, skipping the filters' settling time.
    private func run(
        _ settings: EqualizerSettings, trackGain: Double = 0, frequency: Double,
        amplitude: Float = 0.05, sampleRate: Double = 48_000, interleaved: Bool = false,
        headphones: HeadphoneProfile? = nil, bass: Double = 0, parametric: [SoundFilter] = [], pitch: Double = 0
    ) throws -> (input: [Float], output: [Float]) {
        let control = EqualizerControl()
        control.set(settings, headphones: headphones, trackGain: trackGain, parametric: parametric, pitchSemitones: pitch)
        control.setBass(bass)
        var processor = EqualizerProcessor(control: control, sampleRate: sampleRate, channels: 2)
        defer { processor.deallocate() }
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: interleaved))
        let frames = 1_024
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let step = interleaved ? 2 : 1
        let left = try #require(list[0].mData?.assumingMemoryBound(to: Float.self))
        let second = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : left + 1
        let right = try #require(second)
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
        let boost = try gain(run(settings, frequency: centre))
        #expect(abs(boost - wanted) < 0.1)
        let interleavedBoost = try gain(run(settings, frequency: centre, interleaved: true))
        #expect(abs(interleavedBoost - wanted) < 0.1)
        // Three octaves away hardly anything changes.
        let far = band < 5 ? centre * 8 : centre / 8
        let leak = try gain(run(settings, frequency: far))
        #expect(abs(leak) < 0.7)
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
        let both = try gain(run(settings, trackGain: -3, frequency: 1_000))
        #expect(abs(both + 7) < 0.05)
        settings.isEnabled = false
        let trackOnly = try gain(run(settings, trackGain: -3, frequency: 1_000))
        #expect(abs(trackOnly + 3) < 0.05)
    }

    @Test func headphonesAndBassWorkWithoutTheEqualizer() throws {
        let model = HeadphoneModel(name: "Test", source: "", path: "")
        let shelves = HeadphoneProfile(model: model, preamp: -3, filters: [
            SoundFilter(shape: .lowShelf, frequency: 105, gain: 6, quality: 0.7), SoundFilter(shape: .highShelf, frequency: 8_000, gain: -5, quality: 0.7),
        ])
        for (frequency, wanted) in [(20.0, 3.0), (1_000, -3), (20_000, -8)] {
            let change = try gain(run(EqualizerSettings(), frequency: frequency, headphones: shelves))
            #expect(abs(change - wanted) < 0.3)
        }
        #expect(try gain(run(EqualizerSettings(), frequency: 30, bass: -24)) < -20)
        #expect(try abs(gain(run(EqualizerSettings(), frequency: 2_000, bass: -24))) < 0.3)
    }

    @Test func parametricFilterReachesItsGain() throws {
        let peak = [SoundFilter(shape: .peak, frequency: 1_000, gain: 6, quality: 2)]
        #expect(abs(try gain(run(EqualizerSettings(), frequency: 1_000, parametric: peak)) - 6) < 0.2)
        #expect(abs(try gain(run(EqualizerSettings(), frequency: 125, parametric: peak))) < 0.5)
    }

    @Test func pitchShiftMovesPitchNotLevel() throws {
        func crossings(_ samples: [Float]) -> Int {
            zip(samples, samples.dropFirst()).filter { $0.0 <= 0 && $0.1 > 0 }.count
        }
        let plain = try run(EqualizerSettings(), frequency: 440)
        let up = try run(EqualizerSettings(), frequency: 440, pitch: 12)
        #expect(up.output.allSatisfy { abs($0) <= 1 && $0.isFinite })
        #expect(abs(gain(up)) < 3)
        #expect(crossings(up.output) > crossings(plain.output) * 3 / 2)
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
        let change = try gain(run(settings, frequency: 5_000, sampleRate: 22_050))
        #expect(abs(change) < 0.01)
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
        let change = try 10 * log10(power(mix) / power(nil))
        #expect(abs(change + 6) < 0.1)
    }
}
