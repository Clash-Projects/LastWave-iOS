import AVFoundation
import UniformTypeIdentifiers

/// Decodes the end of one song and the beginning of the next, to plan how they meet.
struct SongListener: Sendable {
    struct Song: Sendable {
        var track: Track
        var source: StreamSource
        /// The song as it is being streamed, so that nothing is fetched twice.
        var media: StreamedMedia?
        var duration: TimeInterval
    }

    /// How much of each song is heard, and at least how much more than the mix.
    private static let window: TimeInterval = 40, margin: TimeInterval = 20

    var lyrics: (any LyricsProviding)?

    /// Nil when the songs are too short to mix.
    func plan(from old: Song, to new: Song, style: MixStyle) async -> MixPlan? {
        let window = max(Self.window, style.plainLength + Self.margin)
        async let ending = heard(old, in: max(0, old.duration - window)...max(1, old.duration))
        async let opening = heard(new, in: 0...max(1, min(window, new.duration)))
        return await MixPlanner.plan(from: ending, to: opening, style: style)
    }

    private func heard(_ song: Song, in range: ClosedRange<TimeInterval>) async -> MixPlanner.Song {
        async let singing = self.singing(in: song.track)
        let samples = try? await Self.samples(of: song, in: range)
        let analysis = samples.flatMap { SongAnalyzer.analyze($0, from: range.lowerBound) }
        return await MixPlanner.Song(duration: song.duration, analysis: analysis, singing: singing)
    }

    /// Only lyrics with times say reliably when somebody sings.
    private func singing(in track: Track) async -> [ClosedRange<TimeInterval>]? {
        guard let lyrics = try? await lyrics?.lyrics(for: track), lyrics.sync != .none else { return nil }
        return lyrics.lines.filter { !$0.text.isEmpty }.map { line in
            // Lines without word times often last until the next one, whatever happens in between.
            let end = line.words.last?.end ?? min(line.end, line.start + 6)
            return line.start...max(end, line.start + 0.5)
        }
    }

    /// Mono, at the rate the analyzer wants. Fails for streams that only the system can open.
    static func samples(of song: Song, in range: ClosedRange<TimeInterval>) async throws -> [Float] {
        if case .file(let file) = song.source { return try await samples(of: file, in: range) }
        guard let media = song.media, song.duration > 0 else { throw LastWaveError.unplayable("This stream can't be read.") }
        // Songs are not equally dense throughout, so take a little more.
        let margin = 0.03
        let share = max(0, range.lowerBound / song.duration - margin)...min(1, range.upperBound / song.duration + margin)
        let file = try await media.excerpt(share)
        defer { try? FileManager.default.removeItem(at: file) }
        return try await samples(of: file, in: range)
    }

    private static func samples(of file: URL, in range: ClosedRange<TimeInterval>) async throws -> [Float] {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw LastWaveError.unplayable("This file has no sound.") }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: 44_100), end: CMTime(seconds: range.upperBound, preferredTimescale: 44_100)
        )
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SongAnalyzer.sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { throw LastWaveError.unplayable("This file can't be decoded.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? LastWaveError.unplayable("This file can't be decoded.") }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = buffer.dataBuffer else { continue }
            let bytes = try block.dataBytes()
            let start = samples.count
            samples.append(contentsOf: repeatElement(0, count: bytes.count / 4))
            samples.withUnsafeMutableBytes { _ = bytes.copyBytes(to: UnsafeMutableRawBufferPointer(rebasing: $0[(start * 4)...])) }
        }
        guard reader.status == .completed else { throw reader.error ?? LastWaveError.unplayable("This file can't be decoded.") }
        return samples
    }
}

extension StreamedMedia {
    /// A file laid out like the whole song that holds only its header and the pieces in `share`, from 0 to 1. Delete it after use.
    func excerpt(_ share: ClosedRange<Double>) async throws -> URL {
        let layout = try await self.layout()
        let type = UTType(layout.contentType)?.preferredFilenameExtension ?? "mp4"
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(type)")
        do {
            try Data(layout.header).write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(layout.length))
            let first = Int64(Double(layout.length) * share.lowerBound), last = Int64(Double(layout.length) * share.upperBound)
            for (index, piece) in layout.pieces.enumerated() where piece.offset <= last && piece.offset + piece.range.size >= first {
                try Task.checkCancellation()
                let data = try await download(index, of: layout).value
                try handle.seek(toOffset: UInt64(piece.offset))
                try handle.write(contentsOf: data)
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        return file
    }
}
