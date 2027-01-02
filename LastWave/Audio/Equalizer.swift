import AVFoundation
import MediaToolbox
import os

/// Second-order filter, normalised so that a0 is 1.
struct Biquad: Sendable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    init() {}

    /// Audio EQ Cookbook. Filters the sample rate cannot carry stay flat.
    init(_ filter: SoundFilter, sampleRate: Double) {
        guard filter.gain != 0, filter.frequency > 0, filter.frequency < sampleRate * 0.45 else { return }
        let amplitude = pow(10, filter.gain / 40)
        let angle = 2 * Double.pi * filter.frequency / sampleRate
        let alpha = sin(angle) / (2 * max(filter.quality, 0.05))
        let a0: Double
        switch filter.shape {
        case .peak:
            a0 = 1 + alpha / amplitude
            b0 = 1 + alpha * amplitude
            b1 = -2 * cos(angle)
            b2 = 1 - alpha * amplitude
            a1 = b1
            a2 = 1 - alpha / amplitude
        case .lowShelf, .highShelf:
            // The high shelf is the low one mirrored at half the sample rate.
            let side = filter.shape == .lowShelf ? 1.0 : -1
            let slant = side * cos(angle), slope = 2 * amplitude.squareRoot() * alpha
            let more = amplitude + 1, less = amplitude - 1
            a0 = more + less * slant + slope
            b0 = amplitude * (more - less * slant + slope)
            b1 = side * 2 * amplitude * (less - more * slant)
            b2 = amplitude * (more - less * slant - slope)
            a1 = side * -2 * (less + more * slant)
            a2 = more + less * slant - slope
        }
        (b0, b1, b2, a1, a2) = (b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0)
    }
}

/// Sound settings the main actor writes and the audio thread reads.
final class EqualizerControl: Sendable {
    private static let own = EqualizerSettings.frequencies.count
    /// Graphic bands, then parametric filters, then the headphones' filters,
    /// then the one that hands over the low end in a mix.
    static let parametricLargest = 10
    fileprivate static let bands = own + parametricLargest + HeadphoneProfile.largest + 1

    fileprivate struct State {
        var filters = [SoundFilter](repeating: .flat, count: EqualizerControl.bands)
        var gain = 0.0
        /// Karaoke vocal cut 0...1 (mid-side, bass preserved).
        var vocalCut = 0.0
        /// Stereo widening 0...1.
        var stereoWidth = 0.0
        /// Automix echo-out: wet amount 0...1 and repeat spacing in seconds.
        var echoAmount = 0.0
        var echoSeconds = 0.375
        /// Independent pitch shift in semitones; 0 leaves audio untouched.
        var pitchSemitones = 0.0
        var version: UInt32 = 1
    }

    /// The audio thread only ever tries this lock, so it never waits for the main actor.
    fileprivate let state = OSAllocatedUnfairLock(initialState: State())

    func set(_ settings: EqualizerSettings, headphones: HeadphoneProfile? = nil, trackGain: Double, vocalCut: Double = 0, stereoWidth: Double = 0,
             parametric: [SoundFilter] = [], parametricPreamp: Double = 0, pitchSemitones: Double = 0) {
        let bands = EqualizerSettings.frequencies.enumerated().map { index, frequency in
            // One octave wide.
            SoundFilter(
                shape: .peak, frequency: frequency,
                gain: settings.isEnabled && settings.gains.indices.contains(index) ? Self.gain(settings.gains[index]) : 0, quality: 2.0.squareRoot()
            )
        }
        let corrections = (0..<HeadphoneProfile.largest).map { index in
            guard let filters = headphones?.filters, filters.indices.contains(index) else { return SoundFilter.flat }
            var filter = filters[index]
            filter.gain = Self.gain(filter.gain)
            return filter
        }
        let placed = (0..<Self.parametricLargest).map { index in
            guard parametric.indices.contains(index) else { return SoundFilter.flat }
            var filter = parametric[index]
            filter.gain = Self.gain(filter.gain)
            filter.frequency = min(max(filter.frequency.isFinite ? filter.frequency : 1_000, 20), 20_000)
            filter.quality = min(max(filter.quality.isFinite ? filter.quality : 1, 0.1), 18)
            return filter
        }
        let gain = Self.gain((settings.isEnabled ? settings.preamp : 0) + parametricPreamp + (headphones?.preamp ?? 0) + trackGain)
        state.withLock { state in
            state.filters.replaceSubrange(0..<Self.bands - 1, with: bands + placed + corrections)
            state.pitchSemitones = pitchSemitones.isFinite ? min(max(pitchSemitones, -12), 12) : 0
            state.gain = gain
            state.vocalCut = vocalCut.isFinite ? min(max(vocalCut, 0), 1) : 0
            state.stereoWidth = stereoWidth.isFinite ? min(max(stereoWidth, 0), 1) : 0
            state.version &+= 1
        }
    }

    /// Turns the low end down by some dB, so that another song can carry it.
    func setBass(_ gain: Double, below frequency: Double = 150) {
        let filter = SoundFilter(shape: .lowShelf, frequency: frequency, gain: Self.gain(gain), quality: 0.7)
        state.withLock { state in
            state.filters[Self.bands - 1] = filter
            state.version &+= 1
        }
    }

    /// Echo-out for a mix: repeats of the outgoing song smear its exit, DJ style.
    func setEcho(amount: Double, seconds: Double = 0.375) {
        state.withLock { state in
            state.echoAmount = amount.isFinite ? min(max(amount, 0), 1) : 0
            state.echoSeconds = seconds.isFinite ? min(max(seconds, 0.05), 1) : 0.375
            state.version &+= 1
        }
    }

    private static func gain(_ gain: Double) -> Double { gain.isFinite ? min(max(gain, -24), 24) : 0 }
}

/// Filter state of one song. Raw memory only, so rendering neither allocates nor waits.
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
    private var vocalCut = 0.0
    private var stereoWidth = 0.0
    private var echoAmount = 0.0
    private var echoSeconds = 0.375
    /// One second of delay line per channel, allocated once.
    private let echoLine: UnsafeMutablePointer<Float>
    private var echoWrite = 0
    /// Low-passed mid signal, so vocal cut keeps the bass.
    private var midLow = 0.0
    private var pitchSemitones = 0.0
    /// Ring buffer per channel for the pitch shifter, allocated once.
    private let pitchLine: UnsafeMutablePointer<Float>
    private var pitchWrite = 0
    private var pitchPhase = 0.0
    private static let pitchSize = 8192
    private static let pitchWindow = 2048.0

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
        echoLine = .allocate(capacity: max(1, Int(sampleRate)) * max(1, channels))
        echoLine.initialize(repeating: 0, count: max(1, Int(sampleRate)) * max(1, channels))
        pitchLine = .allocate(capacity: Self.pitchSize * max(1, channels))
        pitchLine.initialize(repeating: 0, count: Self.pitchSize * max(1, channels))
    }

    func deallocate() {
        filters.deallocate()
        isBandActive.deallocate()
        memory.deallocate()
        echoLine.deallocate()
        pitchLine.deallocate()
    }

    mutating func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        let control = control
        // Settings that are being written right now are picked up with the next buffer.
        _ = control.state.withLockIfAvailableUnchecked { settings in
            guard settings.version != version else { return }
            let isFirst = version == 0
            version = settings.version
            refresh(from: settings)
            if isFirst { level = targetLevel }
        }
        // Flat settings leave the samples bit for bit as they were.
        guard isActive || level != 1, frames > 0 else { return }

        var channel = 0
        var lanes: [(samples: UnsafeMutablePointer<Float>, stride: Int, count: Int)] = []
        for buffer in buffers {
            let stride = Int(buffer.mNumberChannels)
            guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self), stride > 0 else { continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (4 * stride))
            for lane in 0..<stride where channel < channels {
                process(samples + lane, stride: stride, count: count, channel: channel)
                if echoAmount > 0.001 { echo(samples + lane, stride: stride, count: count, channel: channel) }
                lanes.append((samples + lane, stride, count))
                channel += 1
            }
            if echoAmount > 0.001 { echoWrite = (echoWrite + frames) % max(1, Int(sampleRate)) }
        }
        if pitchSemitones != 0, !lanes.isEmpty { pitchShift(lanes) }
        if lanes.count >= 2, vocalCut > 0.001 || stereoWidth > 0.001 {
            stereoTransform(left: lanes[0], right: lanes[1])
        }
        level = targetLevel
    }

    private mutating func refresh(from settings: EqualizerControl.State) {
        isActive = false
        for band in 0..<EqualizerControl.bands {
            let filter = settings.filters[band]
            let gain = filter.gain
            filters[band] = Biquad(filter, sampleRate: sampleRate)
            if gain != 0, !isBandActive[band] {
                for channel in 0..<channels { memory[channel * EqualizerControl.bands + band] = Memory() }
            }
            isBandActive[band] = gain != 0
            if gain != 0 { isActive = true }
        }
        let gain = settings.gain
        targetLevel = gain == 0 ? 1 : Float(pow(10, gain / 20))
        if gain != 0 { isActive = true }
        vocalCut = settings.vocalCut
        stereoWidth = settings.stereoWidth
        echoAmount = settings.echoAmount
        echoSeconds = settings.echoSeconds
        pitchSemitones = settings.pitchSemitones
        if vocalCut > 0.001 || stereoWidth > 0.001 || echoAmount > 0.001 || pitchSemitones != 0 { isActive = true }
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

    /// Feedback delay: each repeat quieter and darker by construction (feedback below 1).
    private func echo(_ samples: UnsafeMutablePointer<Float>, stride: Int, count: Int, channel: Int) {
        let size = max(1, Int(sampleRate))
        let delay = min(max(Int(echoSeconds * sampleRate), 1), size - 1)
        let base = channel * size
        let wet = Float(echoAmount) * 0.55
        for frame in 0..<count {
            let write = (echoWrite + frame) % size
            let read = (write - delay + size) % size
            let input = samples[frame * stride]
            let repeatSample = echoLine[base + read]
            echoLine[base + write] = input + repeatSample * 0.38
            samples[frame * stride] = Self.limit(input + repeatSample * wet)
        }
    }

    /// Two-tap crossfaded delay-line pitch shift: tempo untouched, pitch
    /// moved by `pitchSemitones`. Adds about half a window (~23 ms) of
    /// latency while active; grainy on dense mixes at extreme shifts, which
    /// is the honest limit of a real-time shifter without FFT phase vocoding.
    private mutating func pitchShift(_ lanes: [(samples: UnsafeMutablePointer<Float>, stride: Int, count: Int)]) {
        let ratio = pow(2, pitchSemitones / 12)
        let count = lanes.map(\.count).min() ?? 0
        guard count > 0 else { return }
        let window = Self.pitchWindow
        for frame in 0..<count {
            for (channel, lane) in lanes.enumerated() where channel < channels {
                pitchLine[channel * Self.pitchSize + pitchWrite] = lane.samples[frame * lane.stride]
            }
            let frac = pitchPhase
            let frac2 = frac + 0.5 >= 1 ? frac - 0.5 : frac + 0.5
            let w1 = Float(pow(sin(Double.pi * frac), 2))
            let w2 = Float(pow(cos(Double.pi * frac), 2))
            for (channel, lane) in lanes.enumerated() where channel < channels {
                let base = channel * Self.pitchSize
                func read(_ delay: Double) -> Float {
                    let back = Double(pitchWrite) - delay
                    let whole = Int(floor(back))
                    let part = Float(back - Double(whole))
                    let a = pitchLine[base + ((whole % Self.pitchSize) + Self.pitchSize) % Self.pitchSize]
                    let b = pitchLine[base + (((whole + 1) % Self.pitchSize) + Self.pitchSize) % Self.pitchSize]
                    return a + (b - a) * part
                }
                lane.samples[frame * lane.stride] = Self.limit(read(frac * window) * w1 + read(frac2 * window) * w2)
            }
            pitchWrite = (pitchWrite + 1) % Self.pitchSize
            pitchPhase += (1 - ratio) / window
            pitchPhase -= floor(pitchPhase)
        }
    }

    /// Mid-side vocal cut + widening. Honest karaoke: centred vocals drop,
    /// bass (low-passed mid) and stereo detail stay. Not stem separation.
    private mutating func stereoTransform(
        left: (samples: UnsafeMutablePointer<Float>, stride: Int, count: Int),
        right: (samples: UnsafeMutablePointer<Float>, stride: Int, count: Int)
    ) {
        let count = min(left.count, right.count)
        guard count > 0, sampleRate > 0 else { return }
        let alpha = 1 - exp(-2 * Double.pi * 200 / sampleRate)
        let sideGain = 1 + stereoWidth
        for frame in 0..<count {
            let l = Double(left.samples[frame * left.stride])
            let r = Double(right.samples[frame * right.stride])
            let mid = (l + r) / 2
            let side = (l - r) / 2 * sideGain
            midLow += alpha * (mid - midLow)
            let midOut = midLow + (1 - vocalCut) * (mid - midLow)
            left.samples[frame * left.stride] = Self.limit(Float(midOut + side))
            right.samples[frame * right.stride] = Self.limit(Float(midOut - side))
        }
        if !midLow.isFinite { midLow = 0 }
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
