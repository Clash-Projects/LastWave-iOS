import AVFoundation
import MediaToolbox
import Synchronization

/// Second-order filter, normalised so that a0 is 1.
struct Biquad: Sendable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    init() {}

    /// Peaking filter one octave wide (Audio EQ Cookbook). Bands the sample rate cannot carry stay flat.
    init(peakAt frequency: Double, gain: Double, sampleRate: Double) {
        guard gain != 0, frequency < sampleRate * 0.45 else { return }
        let amplitude = pow(10, gain / 40)
        let angle = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(angle) / (2 * 2.0.squareRoot())
        let a0 = 1 + alpha / amplitude
        b0 = (1 + alpha * amplitude) / a0
        b1 = -2 * cos(angle) / a0
        b2 = (1 - alpha * amplitude) / a0
        a1 = b1
        a2 = (1 - alpha / amplitude) / a0
    }
}

/// Sound settings the main actor writes and the audio thread reads, without locks.
final class EqualizerControl: Sendable {
    fileprivate static let bands = EqualizerSettings.frequencies.count

    /// Band gains, then the overall gain, in dB as `Float` bits.
    // Raw memory because Atomic cannot live in an array; every access is atomic.
    private nonisolated(unsafe) let gains: UnsafeMutablePointer<Atomic<UInt32>>
    fileprivate let version = Atomic<UInt32>(1)

    init() {
        gains = .allocate(capacity: Self.bands + 1)
        for index in 0...Self.bands { (gains + index).initialize(to: Atomic(0)) }
    }

    deinit {
        gains.deinitialize(count: Self.bands + 1)
        gains.deallocate()
    }

    func set(_ settings: EqualizerSettings, trackGain: Double) {
        for index in 0..<Self.bands {
            write(settings.isEnabled && settings.gains.indices.contains(index) ? settings.gains[index] : 0, to: index)
        }
        write((settings.isEnabled ? settings.preamp : 0) + trackGain, to: Self.bands)
        version.wrappingAdd(1, ordering: .releasing)
    }

    private func write(_ gain: Double, to index: Int) {
        gains[index].store(Float(gain.isFinite ? min(max(gain, -24), 24) : 0).bitPattern, ordering: .relaxed)
    }

    fileprivate func gain(at index: Int) -> Double {
        Double(Float(bitPattern: gains[index].load(ordering: .relaxed)))
    }
}

/// Filter state of one song. Raw memory only, so rendering neither allocates nor locks.
struct EqualizerProcessor {
    private struct Memory { var z1 = 0.0, z2 = 0.0 }

    private let control: EqualizerControl
    private let sampleRate: Double
    private let channels: Int
    private let filters: UnsafeMutablePointer<Biquad>
    private let isBandActive: UnsafeMutablePointer<Bool>
    private let memory: UnsafeMutablePointer<Memory>
    private var version: UInt32 = 0
    private var level: Float = 1
    private var targetLevel: Float = 1
    private var isActive = false

    init(control: EqualizerControl, sampleRate: Double, channels: Int) {
        self.control = control
        self.sampleRate = sampleRate
        self.channels = channels
        filters = .allocate(capacity: EqualizerControl.bands)
        filters.initialize(repeating: Biquad(), count: EqualizerControl.bands)
        isBandActive = .allocate(capacity: EqualizerControl.bands)
        isBandActive.initialize(repeating: false, count: EqualizerControl.bands)
        memory = .allocate(capacity: EqualizerControl.bands * channels)
        memory.initialize(repeating: Memory(), count: EqualizerControl.bands * channels)
    }

    func deallocate() {
        filters.deallocate()
        isBandActive.deallocate()
        memory.deallocate()
    }

    mutating func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        let latest = control.version.load(ordering: .acquiring)
        if latest != version {
            let isFirst = version == 0
            version = latest
            refresh()
            if isFirst { level = targetLevel }
        }
        // Flat settings leave the samples bit for bit as they were.
        guard isActive || level != 1, frames > 0 else { return }

        var channel = 0
        for buffer in buffers {
            let stride = Int(buffer.mNumberChannels)
            guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self), stride > 0 else { continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (4 * stride))
            for lane in 0..<stride where channel < channels {
                process(samples + lane, stride: stride, count: count, channel: channel)
                channel += 1
            }
        }
        level = targetLevel
    }

    private mutating func refresh() {
        isActive = false
        for band in 0..<EqualizerControl.bands {
            let gain = control.gain(at: band)
            filters[band] = Biquad(peakAt: EqualizerSettings.frequencies[band], gain: gain, sampleRate: sampleRate)
            if gain != 0, !isBandActive[band] {
                for channel in 0..<channels { memory[channel * EqualizerControl.bands + band] = Memory() }
            }
            isBandActive[band] = gain != 0
            if gain != 0 { isActive = true }
        }
        let gain = control.gain(at: EqualizerControl.bands)
        targetLevel = gain == 0 ? 1 : Float(pow(10, gain / 20))
        if gain != 0 { isActive = true }
    }

    private func process(_ samples: UnsafeMutablePointer<Float>, stride: Int, count: Int, channel: Int) {
        for band in 0..<EqualizerControl.bands where isBandActive[band] {
            let filter = filters[band]
            var state = memory[channel * EqualizerControl.bands + band]
            for frame in 0..<count {
                let input = Double(samples[frame * stride])
                let output = filter.b0 * input + state.z1
                state.z1 = filter.b1 * input - filter.a1 * output + state.z2
                state.z2 = filter.b2 * input - filter.a2 * output
                samples[frame * stride] = Float(output)
            }
            // Bad input must not poison the filter, nor silence leave it grinding on denormals.
            let isUsable = abs(state.z1) < 1e6 && abs(state.z2) < 1e6
            if !isUsable || (abs(state.z1) < 1e-15 && abs(state.z2) < 1e-15) { state = Memory() }
            memory[channel * EqualizerControl.bands + band] = state
        }
        let step = (targetLevel - level) / Float(count)
        for frame in 0..<count {
            samples[frame * stride] = Self.limit(samples[frame * stride] * (level + step * Float(frame + 1)))
        }
    }

    /// Untouched up to 0.9, then bends smoothly and never passes 1.
    static func limit(_ sample: Float) -> Float {
        let size = abs(sample)
        guard size.isFinite else { return 0 }
        guard size > 0.9 else { return sample }
        let bent = 0.9 + 0.1 * tanhf((size - 0.9) / 0.1)
        return sample < 0 ? -bent : bent
    }
}

/// Owned by the tap; `processor` exists between prepare and unprepare.
private struct TapStorage {
    let control: EqualizerControl
    var processor: EqualizerProcessor?
}

extension EqualizerControl {
    /// A mix that runs this control's settings over the track, or nil when the system refuses the tap.
    func audioMix(for track: AVAssetTrack) -> AVAudioMix? {
        let storage = UnsafeMutablePointer<TapStorage>.allocate(capacity: 1)
        storage.initialize(to: TapStorage(control: self))

        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: storage,
            init: { _, clientInfo, storageOut in storageOut.pointee = clientInfo },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: TapStorage.self)
                storage.pointee.processor?.deallocate()
                storage.deinitialize(count: 1)
                storage.deallocate()
            },
            prepare: { tap, _, format in
                let storage = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: TapStorage.self)
                storage.pointee.processor?.deallocate()
                storage.pointee.processor = nil
                let format = format.pointee
                guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                      format.mBitsPerChannel == 32, format.mSampleRate > 0
                else { return }
                storage.pointee.processor = EqualizerProcessor(
                    control: storage.pointee.control, sampleRate: format.mSampleRate, channels: Int(format.mChannelsPerFrame)
                )
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: TapStorage.self)
                storage.pointee.processor?.deallocate()
                storage.pointee.processor = nil
            },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else {
                    framesOut.pointee = 0
                    return
                }
                let storage = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: TapStorage.self)
                storage.pointee.processor?.process(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee)
            }
        )
        var created: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &created) == noErr, let tap = created else {
            storage.deinitialize(count: 1)
            storage.deallocate()
            return nil
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }
}
