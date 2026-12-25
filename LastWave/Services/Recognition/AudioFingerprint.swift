import Accelerate
import Foundation

/// The loudest points of a recording's spectrum, in the form the recognition service compares.
struct AudioFingerprint {
    static let sampleRate = 16_000

    private struct Peak {
        var frame: Int
        var magnitude: Int
        var bin: Int
    }

    private static let size = 2_048
    private static let hop = 128
    private static let bins = size / 2 + 1
    /// Spectra kept at a time.
    private static let history = 256
    /// How far behind the newest spectrum a peak is judged, so that its later neighbours are known.
    private static let peakLag = 46
    private static let envelopeLag = 49
    private static let smallestPower = 1.0 / 64
    private static let nearBins = [-10, -7, -4, -3, 1, 2, 5, 8]
    private static let nearFrames = [-53, -45, 165, 172, 179, 186, 193, 200, 214, 221, 228, 235, 242, 249]
    private static let lowest = 250.0
    /// Upper ends of the four bands, in Hz.
    private static let bandEnds = [520.0, 1_450, 3_500, 5_500]

    let bytes: [UInt8]
    let milliseconds: Int

    var address: String { "data:audio/vnd.shazam.sig;base64," + Data(bytes).base64EncodedString() }

    /// `samples` from -1 to 1 at `sampleRate`; nil when there are too few.
    init?(_ samples: [Float]) {
        guard samples.count >= Self.size, let bands = Self.peaks(in: samples) else { return nil }
        bytes = Self.message(bands, sampleCount: samples.count / Self.hop * Self.hop)
        milliseconds = samples.count * 1_000 / Self.sampleRate
    }

    // MARK: Peaks

    private static func peaks(in samples: [Float]) -> [[Peak]]? {
        // The service's own fingerprints are made from 16-bit samples, which sets the scale of everything below.
        let scaled = [Double](repeating: 0, count: size - hop) + samples.map { Double($0) * 32_767 }
        let window = (0..<size).map { 0.5 * (1 - cos(2 * .pi * Double($0 + 1) / Double(size + 1))) }
        guard let transform = PowerSpectrum(size: size) else { return nil }
        let empty = [Double](repeating: 0, count: bins)
        var spectra = Array(repeating: empty, count: history)
        var envelopes = spectra
        var bands = [[Peak]](repeating: [], count: bandEnds.count)

        for written in 0..<samples.count / hop {
            let start = written * hop
            let spectrum = transform.powers(of: vDSP.multiply(scaled[start..<start + size], window)).map { max($0 / 131_072, 1e-10) }
            spectra[written % history] = spectrum

            // Each bin takes in the two above it, then the last frames take in what is louder now.
            var envelope = spectrum
            for bin in 0..<bins - 2 { envelope[bin] = max(spectrum[bin], spectrum[bin + 1], spectrum[bin + 2]) }
            var running = envelope
            for back in [1, 3, 6] {
                let past = (written - back + history) % history
                running = vDSP.maximum(running, envelopes[past])
                envelopes[past] = running
            }
            envelopes[written % history] = envelope
            if written + 1 > peakLag { collect(written + 1, spectra, envelopes, into: &bands) }
        }
        return bands
    }

    private static func collect(_ written: Int, _ spectra: [[Double]], _ envelopes: [[Double]], into bands: inout [[Peak]]) {
        func place(_ offset: Int) -> Int { ((written + offset) % history + history) % history }
        let spectrum = spectra[place(-peakLag)], envelope = envelopes[place(-envelopeLag)]
        for bin in 10..<bins - 8 {
            let power = spectrum[bin]
            guard power >= smallestPower, power >= envelope[bin], nearBins.allSatisfy({ power > envelope[bin + $0] }),
                  nearFrames.allSatisfy({ power > envelopes[place($0)][bin - 1] }) else { continue }
            // The top of the parabola through the peak and its neighbours, in 64ths of a bin.
            let below = level(spectrum[bin - 1]), top = level(power), above = level(spectrum[bin + 1])
            let bend = top * 2 - below - above
            guard bend > 0 else { continue }
            let refined = Double(bin * 64) + (above - below) * 32 / bend
            let frequency = refined * Double(sampleRate) / Double(size) / 64
            guard frequency >= lowest, let band = bandEnds.firstIndex(where: { frequency < $0 }) else { continue }
            bands[band].append(Peak(frame: written - peakLag, magnitude: Int(top), bin: Int(refined)))
        }
    }

    private static func level(_ power: Double) -> Double { log(max(smallestPower, power)) * 1_477.3 + 6_144 }

    // MARK: Message

    private static func message(_ bands: [[Peak]], sampleCount: Int) -> [UInt8] {
        var body: [UInt8] = []
        for (index, peaks) in bands.enumerated() where !peaks.isEmpty {
            let encoded = encode(peaks)
            body += number(0x6003_0040 + index) + number(encoded.count) + encoded
            body += [UInt8](repeating: 0, count: (4 - encoded.count % 4) % 4)
        }
        let fields = [
            body.count + 8, 0x9411_9C00, 0, 0, 0, 3 << 27, 0, 0, sampleCount + sampleRate * 24 / 100, 15 << 19 + 0x40000, 0x4000_0000, body.count + 8,
        ]
        let content = fields.flatMap { number($0) } + body
        return number(0xCAFE_2580) + number(Int(checksum(content))) + content
    }

    /// Frames count from the peak before; larger steps are written out in full.
    private static func encode(_ peaks: [Peak]) -> [UInt8] {
        var bytes: [UInt8] = []
        var previous = 0
        for peak in peaks {
            if peak.frame - previous >= 255 {
                bytes += [0xFF] + number(peak.frame)
                previous = peak.frame
            }
            bytes += [UInt8(peak.frame - previous)] + number(peak.magnitude, bytes: 2) + number(peak.bin, bytes: 2)
            previous = peak.frame
        }
        return bytes
    }

    private static func number(_ value: Int, bytes: Int = 4) -> [UInt8] { (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }

    /// CRC-32, as in zip files.
    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(~UInt32(0)) { sum, byte in
            (0..<8).reduce(sum ^ UInt32(byte)) { value, _ in value >> 1 ^ (value & 1 == 1 ? 0xEDB8_8320 : 0) }
        }
    }
}

/// Squared sizes of the frequencies in a stretch of sound.
private final class PowerSpectrum {
    private let half: Int
    private let stages: vDSP_Length
    private let setup: FFTSetupD

    init?(size: Int) {
        stages = vDSP_Length(size.trailingZeroBitCount)
        guard let setup = vDSP_create_fftsetupD(stages, FFTRadix(kFFTRadix2)) else { return nil }
        half = size / 2
        self.setup = setup
    }

    deinit { vDSP_destroy_fftsetupD(setup) }

    func powers(of samples: [Double]) -> [Double] {
        // Even samples count as the real part, odd ones as the imaginary part.
        var real = (0..<half).map { samples[$0 * 2] }
        var imaginary = (0..<half).map { samples[$0 * 2 + 1] }
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                guard let realStart = real.baseAddress, let imaginaryStart = imaginary.baseAddress else { return }
                var values = DSPDoubleSplitComplex(realp: realStart, imagp: imaginaryStart)
                vDSP_fft_zripD(setup, &values, 1, stages, FFTDirection(kFFTDirection_Forward))
            }
        }
        // The first value packs both ends of the spectrum, and the transform doubles everything.
        let ends = (real[0] * real[0], imaginary[0] * imaginary[0])
        var powers = zip(real, imaginary).map { ($0 * $0 + $1 * $1) / 4 }
        powers[0] = ends.0 / 4
        powers.append(ends.1 / 4)
        return powers
    }
}
