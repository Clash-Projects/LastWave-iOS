import AVFoundation
import UniformTypeIdentifiers

/// How a remote song is laid out as one clear, seekable file.
struct MediaLayout: Sendable {
    struct Piece: Sendable {
        /// Where the piece starts in the file AVFoundation sees.
        var offset: Int64
        /// Where it comes from.
        var range: HybridRange
        /// A piece that lives at its own address, as DASH segments do.
        var url: URL? = nil
    }

    var header: [UInt8]
    var pieces: [Piece] = []
    var decryptor: CencDecryptor?
    var contentType = AVFileType.mp4.rawValue
    /// Download of the first piece, begun while the header was still on its way.
    var firstFetch: Task<RangeFetcher.Answer, any Error>?

    var length: Int64 { pieces.last.map { $0.offset + $0.range.size } ?? Int64(header.count) }

    /// Clear bytes of one piece, from disk when they were fetched before.
    func load(_ piece: Piece, over http: RangeFetcher) async throws -> Data {
        let key = PieceCache.key("\(http.url.absoluteString) \(piece.range.start)-\(piece.range.end)")
        if let cached = await PieceCache.shared.data(for: key) { return cached }
        let data = try await fetch(piece, over: http)
        await PieceCache.shared.store(data, for: key)
        return data
    }

    func fetch(_ piece: Piece, over http: RangeFetcher) async throws -> Data {
        let source = piece.url.map { RangeFetcher(url: $0, session: http.session) } ?? http
        let data = if let firstFetch, piece.offset == pieces.first?.offset {
            try await firstFetch.value.data
        } else {
            try await source.fetch(piece.range).data
        }
        guard data.count == Int(piece.range.size) else { throw [UInt8].damaged }
        guard let decryptor else { return data }
        var bytes = [UInt8](data)
        try decryptor.decrypt(&bytes, at: piece.range.start)
        return Data(bytes)
    }
}

extension MediaLayout {
    /// An addon's encrypted or clear fragments.
    static func hybrid(_ plan: HybridPlan, over http: RangeFetcher) async throws -> MediaLayout {
        guard let firstRange = plan.ranges.first, plan.initRange.isValid, plan.ranges.allSatisfy(\.isValid) else {
            throw LastWaveError.unplayable("The addon sent a song that can't be read.")
        }
        let firstFetch = Task { try await http.fetch(firstRange) }
        async let scanned = fragments(in: plan.ranges, over: http)
        var header = [UInt8](try await http.fetch(plan.initRange).data)
        guard header.count == Int(plan.initRange.size) else { throw [UInt8].damaged }
        let decryptor = try plan.encrypted ? CencDecryptor(clearing: &header, plan: plan) : nil

        var offset: Int64 = 0
        var pieces = plan.ranges.map { range in
            defer { offset += range.size }
            return Piece(offset: offset, range: range)
        }
        if let moov = try header.box("moov", in: 0..<header.count).flatMap({ try PlainMP4Header(header, moov: $0) }) {
            header = try await plain(moov, pieces: pieces, fragments: scanned)
        }
        for index in pieces.indices { pieces[index].offset += Int64(header.count) }
        return MediaLayout(header: header, pieces: pieces, decryptor: decryptor, firstFetch: firstFetch)
    }

    /// The fragments of every range, in order.
    private static func fragments(in ranges: [HybridRange], over http: RangeFetcher) async throws -> [[FragmentScanner.Fragment]] {
        try await withThrowingTaskGroup(of: (Int, [FragmentScanner.Fragment]).self) { group in
            var waiting = ranges.enumerated().makeIterator()
            func scanNext() {
                guard let (index, range) = waiting.next() else { return }
                group.addTask { (index, try await FragmentScanner.fragments(in: range, over: http)) }
            }
            // A few at a time: requests that queue behind hundreds of others would run into their timeout.
            for _ in 0..<8 { scanNext() }
            var found = [[FragmentScanner.Fragment]](repeating: [], count: ranges.count)
            for try await (index, fragments) in group {
                found[index] = fragments
                scanNext()
            }
            return found
        }
    }

    /// `pieces` count from the end of the header, which is not written yet.
    private static func plain(_ movie: PlainMP4Header, pieces: [Piece], fragments: [[FragmentScanner.Fragment]]) throws -> [UInt8] {
        var runs: [SampleRun] = []
        for (piece, fragments) in zip(pieces, fragments) {
            for fragment in fragments {
                let shift = Int(piece.offset + fragment.offset - piece.range.start)
                for var run in try movie.runs(in: fragment.moof, at: fragment.offset, length: Int(piece.range.end - fragment.offset + 1)) {
                    run.offset += shift
                    runs.append(run)
                }
            }
        }
        return try movie.bytes(for: runs, payload: pieces.last.map { $0.offset + $0.range.size } ?? 0)
    }

    /// DASH segments at their own addresses, laid out as the fragmented MP4 they already are.
    static func dash(_ plan: DashPlan) async throws -> MediaLayout {
        let headerFetcher = RangeFetcher(url: plan.initialization)
        let first = try await headerFetcher.fetch(HybridRange(start: 0, end: 131_071))
        var header = [UInt8](first.data)
        if let total = first.total, total > Int64(header.count) {
            header += [UInt8](try await headerFetcher.fetch(HybridRange(start: Int64(header.count), end: total - 1)).data)
            guard Int64(header.count) == total else { throw [UInt8].damaged }
        }
        // One-byte probes learn each segment's size without downloading the song to start it.
        let sizes = try await sizes(of: plan.segments)
        var offset: Int64 = 0
        var pieces: [Piece] = []
        for (url, size) in zip(plan.segments, sizes) {
            pieces.append(Piece(offset: offset, range: HybridRange(start: 0, end: size - 1), url: url))
            offset += size
        }
        if let moov = try header.box("moov", in: 0..<header.count).flatMap({ try PlainMP4Header(header, moov: $0) }) {
            let scanned = try await fragments(of: pieces)
            header = try plain(moov, pieces: pieces, fragments: scanned)
        }
        for index in pieces.indices { pieces[index].offset += Int64(header.count) }
        return MediaLayout(header: header, pieces: pieces)
    }

    private static func sizes(of urls: [URL]) async throws -> [Int64] {
        try await withThrowingTaskGroup(of: (Int, Int64).self) { group in
            var waiting = Array(urls.enumerated()).makeIterator()
            func probeNext() {
                guard let (index, url) = waiting.next() else { return }
                group.addTask {
                    let answer = try await RangeFetcher(url: url).fetch(HybridRange(start: 0, end: 0))
                    guard let total = answer.total, total > 0 else { throw [UInt8].damaged }
                    return (index, total)
                }
            }
            for _ in 0..<8 { probeNext() }
            var sizes = [Int64](repeating: 0, count: urls.count)
            for try await (index, size) in group {
                sizes[index] = size
                probeNext()
            }
            return sizes
        }
    }

    private static func fragments(of pieces: [Piece]) async throws -> [[FragmentScanner.Fragment]] {
        try await withThrowingTaskGroup(of: (Int, [FragmentScanner.Fragment]).self) { group in
            var waiting = Array(pieces.enumerated()).makeIterator()
            func scanNext() {
                guard let (index, piece) = waiting.next() else { return }
                group.addTask {
                    guard let url = piece.url else { throw [UInt8].damaged }
                    return (index, try await FragmentScanner.fragments(in: piece.range, over: RangeFetcher(url: url)))
                }
            }
            for _ in 0..<8 { scanNext() }
            var found = [[FragmentScanner.Fragment]](repeating: [], count: pieces.count)
            for try await (index, fragments) in group {
                found[index] = fragments
                scanNext()
            }
            return found
        }
    }

    /// Any other file on a server, read in chunks: googlevideo throttles or refuses larger and open-ended ranges.
    static func progressive(over http: RangeFetcher) async throws -> MediaLayout {
        let first = try await http.fetch(HybridRange(start: 0, end: 131_071))
        let start = [UInt8](first.data)
        guard let total = first.total, total >= Int64(start.count), total < Int64.max / 2 else {
            throw LastWaveError.badResponse("The server didn't say how long the song is.")
        }
        if OpusInMP4.isWebM(start) {
            guard total <= OpusInMP4.largest else { throw LastWaveError.unplayable("This song is too long to play as Opus.") }
            return MediaLayout(header: try OpusInMP4.wrap(try await whole(start, total: total, over: http)))
        }
        guard (try? start.fourCC(at: 4)) == "ftyp" else {
            return MediaLayout(header: start, pieces: chunks(from: Int64(start.count), to: total), contentType: contentType(of: start, first.mimeType))
        }
        if let (movie, ranges) = try fragmented(start, total: total), let begin = ranges.first?.start, let end = ranges.last?.end, end < total {
            let whole = Piece(offset: 0, range: HybridRange(start: begin, end: end))
            let scanned = try await fragments(in: ranges, over: http).flatMap(\.self)
            let header = try plain(movie, pieces: [whole], fragments: [scanned])
            var pieces = chunks(from: begin, to: end + 1)
            // What the first request already brought becomes a piece of its own.
            var firstFetch: Task<RangeFetcher.Answer, any Error>?
            let known = min(Int64(start.count), end + 1)
            if known > begin {
                pieces = [Piece(offset: begin, range: HybridRange(start: begin, end: known - 1))] + chunks(from: known, to: end + 1)
                let data = first.data.dropFirst(Int(begin)).prefix(Int(known - begin))
                firstFetch = Task { RangeFetcher.Answer(data: Data(data)) }
            }
            for index in pieces.indices { pieces[index].offset += Int64(header.count) - begin }
            return MediaLayout(header: header, pieces: pieces, firstFetch: firstFetch)
        }
        return MediaLayout(header: start, pieces: chunks(from: Int64(start.count), to: total))
    }

    /// The rest of a file whose first bytes are here, in parallel.
    private static func whole(_ start: [UInt8], total: Int64, over http: RangeFetcher) async throws -> [UInt8] {
        let rest = chunks(from: Int64(start.count), to: total)
        let parts = try await withThrowingTaskGroup(of: (Int64, Data).self) { group in
            for piece in rest { group.addTask { (piece.offset, try await http.fetch(piece.range).data) } }
            return try await group.reduce(into: [Int64: Data]()) { $0[$1.0] = $1.1 }
        }
        let file = rest.reduce(into: start) { $0 += parts[$1.offset] ?? Data() }
        guard file.count == Int(total) else { throw [UInt8].damaged }
        return file
    }

    private static func chunks(from start: Int64, to end: Int64) -> [Piece] {
        stride(from: start, to: end, by: 524_288).map { Piece(offset: $0, range: HybridRange(start: $0, end: min($0 + 524_288, end) - 1)) }
    }

    /// The movie header and the places of the fragments, or nil when this is an ordinary MP4.
    private static func fragmented(_ start: [UInt8], total: Int64) throws -> (PlainMP4Header, [HybridRange])? {
        var movie: PlainMP4Header?
        var offset = 0
        while start.count - offset >= 16 {
            let (type, size, header) = try start.boxHeader(at: offset)
            // shortcut: without a sidx the fragments are walked one request at a time, slow to start for a long song; read the mfra if such sources turn up.
            if type == "moof" { return movie.map { ($0, [HybridRange(start: Int64(offset), end: total - 1)]) } }
            guard size >= UInt64(header), size <= UInt64(start.count - offset) else { return nil }
            let box = MP4Box(type: type, start: offset, content: offset + header..<offset + Int(size))
            if type == "moov" {
                movie = try PlainMP4Header(start, moov: box)
                if movie == nil { return nil }
            }
            if type == "sidx", let movie, let ranges = try FragmentScanner.ranges(in: box, of: start) { return (movie, ranges) }
            offset = box.end
        }
        return nil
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

    init(_ plan: SabrPlan) { self.init(http: RangeFetcher(plan)) { try await .progressive(over: $0) } }

    init(_ plan: DashPlan) {
        self.init(http: RangeFetcher(url: plan.initialization)) { _ in try await .dash(plan) }
    }

    init(_ url: URL, headers: [String: String], session: URLSession = RangeFetcher.session) {
        self.init(http: RangeFetcher(url: url, headers: headers, session: session)) { try await .progressive(over: $0) }
    }

    deinit {
        opening.cancel()
        downloads.values.forEach { $0.cancel() }
    }

    func layout() async throws -> MediaLayout { try await opening.value }

    /// Writes the whole song as one clear file: the header, then every piece in
    /// order. Pieces the player already fetched come from the piece cache, so a
    /// song that played through is assembled without downloading it twice.
    func assemble(to destination: URL) async throws {
        let layout = try await self.layout()
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        try file.write(contentsOf: Data(layout.header))
        for piece in layout.pieces.sorted(by: { $0.offset < $1.offset }) {
            try Task.checkCancellation()
            try file.write(contentsOf: try await layout.load(piece, over: http))
        }
    }

    /// Everything from `offset` to the end of the piece that holds it.
    func data(at offset: Int64) async throws -> Data {
        let layout = try await self.layout()
        guard offset >= 0, offset < layout.length else { throw [UInt8].damaged }
        let index = layout.pieces.lastIndex { $0.offset <= offset }
        guard let index else {
            if layout.pieces.indices.contains(0), !fetched.contains(0) { download(0, of: layout) }
            // In portions: a whole song can be in here, and most of it would be copied for nothing.
            return Data(layout.header[Int(offset)...].prefix(524_288))
        }
        let data = try await download(index, of: layout).value
        // Only now, so that what the player waits for has the line to itself.
        for next in layout.pieces.indices.dropFirst(index + 1).prefix(2) where !fetched.contains(next) { download(next, of: layout) }
        return data.dropFirst(Int(offset - layout.pieces[index].offset))
    }

    @discardableResult
    func download(_ index: Int, of layout: MediaLayout) -> Task<Data, any Error> {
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
