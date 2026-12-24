import AVFoundation
import UniformTypeIdentifiers

/// How a remote song is laid out as one clear, seekable file.
struct MediaLayout: Sendable {
    struct Piece: Sendable {
        /// Where the piece starts in the file AVFoundation sees.
        var offset: Int64
        /// Where it comes from.
        var range: HybridRange
    }

    var header: [UInt8]
    var pieces: [Piece] = []
    var decryptor: CencDecryptor?
    var isFragmented = false
    var contentType = AVFileType.mp4.rawValue
    /// Pieces to have under way beyond the one being read.
    var readAhead = 5
    /// Download of the first piece, begun while the header was still on its way.
    var firstFetch: Task<RangeFetcher.Answer, any Error>?

    var length: Int64 { pieces.last.map { $0.offset + $0.range.size } ?? Int64(header.count) }

    /// Clear bytes of one piece, from disk when they were fetched before.
    func load(_ piece: Piece, over http: RangeFetcher) async throws -> Data {
        let key = PieceCache.key("\(http.url.absoluteString) \(piece.range.start)-\(piece.range.end) \(piece.offset)")
        if let cached = await PieceCache.shared.data(for: key) { return cached }
        let data = try await fetch(piece, over: http)
        await PieceCache.shared.store(data, for: key)
        return data
    }

    func fetch(_ piece: Piece, over http: RangeFetcher) async throws -> Data {
        let data = if let firstFetch, piece.offset == pieces.first?.offset {
            try await firstFetch.value.data
        } else {
            try await http.fetch(piece.range).data
        }
        guard data.count == Int(piece.range.size) else { throw [UInt8].damaged }
        let distance = isFragmented ? piece.offset - piece.range.start : 0
        guard decryptor != nil || distance != 0 else { return data }
        var bytes = [UInt8](data)
        try decryptor?.decrypt(&bytes, at: piece.range.start)
        if distance != 0 { try FragmentedMP4.relocate(&bytes, by: distance) }
        return Data(bytes)
    }
}

extension MediaLayout {
    /// An addon's encrypted or clear fragments, laid out behind a header the player understands.
    static func hybrid(_ plan: HybridPlan, over http: RangeFetcher) async throws -> MediaLayout {
        guard let firstRange = plan.ranges.first, plan.initRange.isValid, plan.ranges.allSatisfy(\.isValid) else {
            throw LastWaveError.unplayable("The addon sent a song that can't be read.")
        }
        // The file may carry its own index between the header and the first fragment. It stays right
        // only while the layout matches the original byte for byte.
        var headerRange = plan.initRange
        let isContiguous = zip(plan.ranges, plan.ranges.dropFirst()).allSatisfy { $1.start == $0.end + 1 }
        if headerRange.start == 0, isContiguous, (1...262_144).contains(firstRange.start - headerRange.end - 1) {
            headerRange.end = firstRange.start - 1
        }
        let firstFetch = Task { try await http.fetch(firstRange) }
        var header = [UInt8](try await http.fetch(headerRange).data)
        guard header.count == Int(headerRange.size) else { throw [UInt8].damaged }

        let decryptor = try plan.encrypted ? CencDecryptor(clearing: &header, plan: plan) : nil
        let boxes = try header.boxes(in: 0..<header.count)
        guard let moov = boxes.first(where: { $0.type == "moov" }) else { throw [UInt8].damaged }
        try FragmentedMP4.clearDurations(in: &header, moov: moov)
        // Playable without an index too, only slower to start.
        if !boxes.contains(where: { $0.type == "sidx" }), let added = try? await index(for: plan.ranges, header: header, moov: moov, over: http) {
            header += added
        }

        var offset = Int64(header.count)
        let pieces = plan.ranges.map { range in
            defer { offset += range.size }
            return Piece(offset: offset, range: range)
        }
        return MediaLayout(header: header, pieces: pieces, decryptor: decryptor, isFragmented: true, firstFetch: firstFetch)
    }

    /// Builds the missing index from the first bytes of every fragment.
    private static func index(for ranges: [HybridRange], header: [UInt8], moov: MP4Box, over http: RangeFetcher) async throws -> [UInt8] {
        guard let trak = try header.box("trak", in: moov.content), let tkhd = try header.box("tkhd", in: trak.content),
              let mdhd = try header.box("mdia", "mdhd", in: trak.content)
        else { throw [UInt8].damaged }
        let track = try header.u32(at: tkhd.content.lowerBound + (header.number(at: tkhd.content.lowerBound, bytes: 1) == 1 ? 20 : 12))
        let timescale = try header.u32(at: mdhd.content.lowerBound + (header.number(at: mdhd.content.lowerBound, bytes: 1) == 1 ? 20 : 12))

        let timings = try await withThrowingTaskGroup(of: (Int, UInt64, UInt64).self) { group in
            for (position, range) in ranges.enumerated() {
                let isLast = position == ranges.count - 1
                group.addTask {
                    let length: Int64 = isLast ? 65_536 : 1_024
                    let head = try await http.fetch(HybridRange(start: range.start, end: range.start + min(range.end - range.start, length - 1)))
                    let timing = try FragmentedMP4.timing(of: [UInt8](head.data), needsDuration: isLast)
                    return (position, timing.start, timing.duration)
                }
            }
            var timings = [(start: UInt64, duration: UInt64)](repeating: (0, 0), count: ranges.count)
            for try await (position, start, duration) in group { timings[position] = (start, duration) }
            return timings
        }
        guard let last = timings.last else { throw [UInt8].damaged }
        return try FragmentedMP4.index(
            track: track, timescale: timescale,
            segments: zip(timings, ranges).map { ($0.start, $1.size) }, end: last.start &+ last.duration
        )
    }

    /// Any other file on a server, read in chunks: googlevideo throttles or refuses larger and open-ended ranges.
    static func progressive(over http: RangeFetcher) async throws -> MediaLayout {
        let chunk: Int64 = 524_288
        let first = try await http.fetch(HybridRange(start: 0, end: chunk - 1))
        guard let total = first.total, total >= Int64(first.data.count) else { throw LastWaveError.badResponse("The server didn't say how long the song is.") }
        var header = [UInt8](first.data)
        let isMP4 = (try? header.fourCC(at: 4)) == "ftyp"
        if isMP4, let moov = try header.boxes(in: 0..<header.count, cutShort: true).first(where: { $0.type == "moov" }), moov.end < header.count {
            try FragmentedMP4.clearDurations(in: &header, moov: moov)
        }
        let pieces = stride(from: Int64(header.count), to: total, by: Int(chunk)).map {
            Piece(offset: $0, range: HybridRange(start: $0, end: min($0 + chunk, total) - 1))
        }
        return MediaLayout(header: header, pieces: pieces, contentType: isMP4 ? AVFileType.mp4.rawValue : contentType(of: header, first.mimeType), readAhead: 2)
    }

    /// Servers often label music as plain bytes, so the content decides first.
    private static func contentType(of header: [UInt8], _ mimeType: String?) -> String {
        if header.starts(with: Array("fLaC".utf8)) { return UTType(mimeType: "audio/flac")?.identifier ?? "org.xiph.flac" }
        if header.starts(with: Array("ID3".utf8)) { return UTType.mp3.identifier }
        let type = mimeType.flatMap { UTType(mimeType: $0, conformingTo: .audio) } ?? .mp3
        return type.isDeclared ? type.identifier : UTType.mp3.identifier
    }
}

/// One remote song, fetched piece by piece and read ahead of the player.
actor StreamedMedia {
    private let http: RangeFetcher
    private let opening: Task<MediaLayout, any Error>
    private var downloads: [Int: Task<Data, any Error>] = [:]
    private var fetched: Set<Int> = []

    init(http: RangeFetcher, open: @escaping @Sendable (RangeFetcher) async throws -> MediaLayout) {
        self.http = http
        opening = Task { try await open(http) }
    }

    init(_ plan: HybridPlan, session: URLSession = RangeFetcher.session) {
        self.init(http: RangeFetcher(url: plan.cdnUrl, session: session)) { try await .hybrid(plan, over: $0) }
    }

    init(_ url: URL, headers: [String: String], session: URLSession = RangeFetcher.session) {
        self.init(http: RangeFetcher(url: url, headers: headers, session: session)) { try await .progressive(over: $0) }
    }

    deinit {
        opening.cancel()
        downloads.values.forEach { $0.cancel() }
    }

    func layout() async throws -> MediaLayout { try await opening.value }

    /// Everything from `offset` to the end of the piece that holds it.
    func data(at offset: Int64) async throws -> Data {
        let layout = try await self.layout()
        guard offset >= 0, offset < layout.length else { throw [UInt8].damaged }
        let index = layout.pieces.lastIndex { $0.offset <= offset }
        let first = index ?? 0
        for next in layout.pieces.indices.dropFirst(first).prefix(layout.readAhead + 1) where !fetched.contains(next) { download(next, of: layout) }
        guard let index else { return Data(layout.header[Int(offset)...]) }
        return try await download(index, of: layout).value.dropFirst(Int(offset - layout.pieces[index].offset))
    }

    @discardableResult
    private func download(_ index: Int, of layout: MediaLayout) -> Task<Data, any Error> {
        if let running = downloads[index] { return running }
        let task = Task { [http] in try await layout.load(layout.pieces[index], over: http) }
        downloads[index] = task
        Task { [weak self] in
            let arrived = (try? await task.value) != nil
            await self?.finished(index, arrived: arrived)
        }
        return task
    }

    private func finished(_ index: Int, arrived: Bool) {
        downloads[index] = nil
        if arrived { fetched.insert(index) }
    }
}
