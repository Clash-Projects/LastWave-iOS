import Foundation

/// Reads one song over SABR, YouTube's streaming protocol: a request names a moment, and the answer brings the
/// segments around it. They are pieces of the ordinary file, so they are served by byte range like any other.
/// The protocol's messages follow InnerTubeX (GPL-3.0, see UPSTREAM_NOTICES.md).
actor SabrSession {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// One segment as the file's index lists it.
    struct Entry: Equatable {
        var range: Range<Int64>
        /// Milliseconds.
        var start: Int
        var length: Int
    }

    private let plan: SabrPlan
    private let send: Send
    private var url: URL
    private var cookie: Data?
    private var contexts: [Int: (value: Data, isOn: Bool)] = [:]
    private var requests = 0
    private var opening: Task<Void, any Error>?
    private var head = Data()
    private var entries: [Entry] = []
    /// Segments by where they start in the file.
    private var segments: [Int64: Data] = [:]
    private var asking: [Int: Task<Void, any Error>] = [:]

    init(_ plan: SabrPlan, send: @escaping Send = { try await RangeFetcher.session.data(for: $0) }) {
        self.plan = plan
        self.send = send
        url = plan.url
    }

    func fetch(_ range: HybridRange) async throws -> RangeFetcher.Answer {
        try await open()
        let end = min(range.end + 1, plan.length)
        guard range.start < end else { throw [UInt8].damaged }
        for (index, entry) in entries.enumerated() where entry.range.overlaps(range.start..<end) { try await load(index) }

        var data = Data()
        var position = range.start
        while position < end {
            let (start, part): (Int64, Data)
            if position < Int64(head.count) {
                (start, part) = (0, head)
            } else if let entry = entries.first(where: { $0.range.contains(position) }), let segment = segments[entry.range.lowerBound] {
                (start, part) = (entry.range.lowerBound, segment)
            } else {
                throw [UInt8].damaged
            }
            let piece = part.dropFirst(Int(position - start)).prefix(Int(end - position))
            data += piece
            position += Int64(piece.count)
        }
        return RangeFetcher.Answer(data: data, total: plan.length, mimeType: "audio/mp4")
    }

    // MARK: Segments

    private func open() async throws {
        guard entries.isEmpty else { return }
        let task = if let opening { opening } else { Task { try await readHead() } }
        opening = task
        defer { opening = nil }
        try await task.value
    }

    private func readHead() async throws {
        try await ask(at: 0, isFirst: true)
        entries = try Self.index(of: [UInt8](head))
        guard entries.last?.range.upperBound == plan.length else { throw [UInt8].damaged }
    }

    private func load(_ index: Int) async throws {
        let entry = entries[index]
        guard segments[entry.range.lowerBound] == nil else { return }
        // The middle, so that rounding can't bring a neighbour instead.
        let middle = entry.start + entry.length / 2
        let task = if let running = asking[index] { running } else { Task { try await ask(at: middle, isFirst: false) } }
        asking[index] = task
        defer { asking[index] = nil }
        try await task.value
        guard segments[entry.range.lowerBound]?.count == entry.range.count else {
            throw LastWaveError.unplayable("YouTube stopped sending this song.")
        }
    }

    /// The segments an MP4's `sidx` lists. `head` is everything before the first of them.
    static func index(of head: [UInt8]) throws -> [Entry] {
        guard let box = try head.boxes(in: 0..<head.count).first(where: { $0.type == "sidx" }),
              let ranges = try FragmentScanner.ranges(in: box, of: head) else { throw [UInt8].damaged }
        let scale = try head.u32(at: box.content.lowerBound + 8)
        guard scale > 0 else { throw [UInt8].damaged }
        // Each entry is twelve bytes at the end of the box: size, duration, flags.
        let first = box.end - 12 * ranges.count
        var ticks = 0
        return try ranges.enumerated().map { index, range in
            let length = try head.u32(at: first + 12 * index + 4)
            defer { ticks += length }
            return Entry(range: range.start..<range.end + 1, start: ticks * 1_000 / scale, length: length * 1_000 / scale)
        }
    }

    // MARK: Requests

    private func ask(at time: Int, isFirst: Bool) async throws {
        for _ in 0..<4 {
            requests += 1
            let address = url.appending(queryItems: [URLQueryItem(name: "rn", value: String(requests)), URLQueryItem(name: "alr", value: "yes")])
            var request = URLRequest(url: address, timeoutInterval: 12)
            request.httpMethod = "POST"
            request.httpBody = body(at: time, isFirst: isFirst)
            request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            request.setValue("application/vnd.yt-ump", forHTTPHeaderField: "Accept")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            request.setValue(plan.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(plan.origin, forHTTPHeaderField: "Origin")
            request.setValue(plan.origin.map { $0 + "/" }, forHTTPHeaderField: "Referer")
            let (data, response) = try await send(request)
            guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
                throw LastWaveError.http(status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            }
            let (gotMedia, pause) = try read([UInt8](data))
            if gotMedia { return }
            // A redirect, or a request to wait.
            try await Task.sleep(for: .milliseconds(min(pause, 3_000)))
        }
        throw LastWaveError.unplayable("YouTube stopped sending this song.")
    }

    private func body(at time: Int, isFirst: Bool) -> Data {
        func format(_ format: SabrPlan.Format) -> Wire {
            var wire = Wire()
            wire.add(1, format.itag)
            wire.add(2, format.modified)
            if let tags = format.tags, !tags.isEmpty { wire.add(3, Data(tags.utf8)) }
            return wire
        }
        var state = Wire()
        state.add(21, plan.videoHeight)
        if time > 0 { state.add(28, time) }
        state.add(34, 1)
        state.add(35, Float(1))
        // Sound only.
        state.add(40, 1)
        if let track = plan.audioTrack { state.add(69, Data(track.utf8)) }

        // "All of the picture is here already."
        let everything = Int(Int32.max)
        var span = Wire()
        span.add(2, everything)
        span.add(3, 1_000)
        var picture = Wire()
        picture.add(1, format(plan.video))
        for field in 3...5 { picture.add(field, everything) }
        picture.add(6, span)

        var client = Wire()
        client.add(16, plan.clientNumber)
        client.add(17, Data(plan.clientVersion.utf8))
        var context = Wire()
        context.add(1, client)
        if let token = plan.token { context.add(2, token) }
        if let cookie { context.add(3, cookie) }
        for (type, value) in contexts where value.isOn {
            var entry = Wire()
            entry.add(1, type)
            entry.add(2, value.value)
            context.add(5, entry)
        }

        var body = Wire()
        body.add(1, state)
        if !isFirst { body.add(2, format(plan.audio)) }
        body.add(2, format(plan.video))
        body.add(3, picture)
        body.add(5, plan.configuration)
        body.add(16, format(plan.audio))
        body.add(17, format(plan.video))
        body.add(19, context)
        return body.data
    }

    // MARK: Answers

    /// Takes the parts of an answer in. Returns whether sound came, and how long to wait before asking again.
    private func read(_ bytes: [UInt8]) throws -> (Bool, pause: Int) {
        var open: [UInt8: (start: Int64, isHead: Bool, isOurs: Bool, data: Data)] = [:]
        var gotMedia = false
        var hasMoved = false
        var wantsProof = false
        var pause = 0
        var offset = 0
        while offset < bytes.count {
            let type = try bytes.umpNumber(at: &offset)
            let size = try bytes.umpNumber(at: &offset)
            guard size <= bytes.count - offset else { throw [UInt8].damaged }
            let part = Array(bytes[offset..<offset + size])
            offset += size
            switch type {
            case 20: // A segment begins.
                let fields = try Wire.fields(of: part)
                let identity = try fields.data(13).map { try Wire.fields(of: [UInt8]($0)) }
                let itag = fields.number(3) ?? identity?.number(1)
                open[UInt8(truncatingIfNeeded: fields.number(1) ?? 0)] = (Int64(fields.number(6) ?? 0), fields.number(8) == 1, itag == plan.audio.itag, Data())
            case 21: // Some of its bytes, after the number it was given.
                if let id = part.first { open[id]?.data += part.dropFirst() }
            case 22: // It is complete.
                guard let id = part.first, let segment = open.removeValue(forKey: id), segment.isOurs, !segment.data.isEmpty else { continue }
                gotMedia = true
                if segment.isHead { head = segment.data } else { segments[segment.start] = segment.data }
            case 35: // How to ask next.
                let fields = try Wire.fields(of: part)
                pause = fields.number(4) ?? 0
                cookie = fields.data(7) ?? cookie
            case 43: // Another server has it.
                guard let address = try Wire.fields(of: part).data(1).flatMap({ URL(string: String(decoding: $0, as: UTF8.self)) }), Self.isAllowed(address)
                else { throw [UInt8].damaged }
                url = address
                hasMoved = true
            case 57: // Something to send back.
                let fields = try Wire.fields(of: part)
                if let type = fields.number(1), let value = fields.data(3) { contexts[type] = (value, fields.number(4) == 1) }
            case 58: // Whether the proof was good enough.
                wantsProof = try Wire.fields(of: part).number(1) ?? 0 > 1
            case 44, 46: // An error, or "ask the player again".
                throw LastWaveError.unplayable("YouTube refused to send this song.")
            case 59: // Which of those things to send.
                let fields = try Wire.fields(of: part)
                for type in fields.numbers(1) { contexts[type]?.isOn = true }
                for type in fields.numbers(2) { contexts[type]?.isOn = false }
                for type in fields.numbers(3) { contexts[type] = nil }
            default: break
            }
        }
        // It may still send the beginning.
        if wantsProof, !gotMedia, !hasMoved { throw LastWaveError.unplayable("YouTube wants proof that this is not a bot.") }
        return (gotMedia, pause)
    }

    static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" && url.host()?.lowercased().hasSuffix(".googlevideo.com") == true && url.path() == "/videoplayback"
    }
}

extension RangeFetcher {
    init(_ plan: SabrPlan) {
        let session = SabrSession(plan)
        // Names the file, whatever address it came from this time.
        self.init(url: URL(string: "sabr:\(plan.videoID)-\(plan.audio.itag)-\(plan.audio.modified)") ?? plan.url)
        other = { try await session.fetch($0) }
    }
}

/// Protocol buffers, as far as SABR needs them.
struct Wire {
    enum Value {
        case number(Int)
        case data(Data)
    }

    private(set) var data = Data()

    private mutating func varint(_ value: Int) {
        var rest = UInt64(bitPattern: Int64(value))
        while rest > 0x7F {
            data.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        data.append(UInt8(rest))
    }

    mutating func add(_ field: Int, _ value: Int) {
        varint(field << 3)
        varint(value)
    }

    mutating func add(_ field: Int, _ value: Float) {
        varint(field << 3 | 5)
        withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
    }

    mutating func add(_ field: Int, _ value: Data) {
        varint(field << 3 | 2)
        varint(value.count)
        data += value
    }

    mutating func add(_ field: Int, _ message: Wire) { add(field, message.data) }

    static func fields(of bytes: [UInt8]) throws -> [(field: Int, value: Value)] {
        var offset = 0
        func varint() throws -> Int {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                guard offset < bytes.count else { throw [UInt8].damaged }
                let byte = bytes[offset]
                offset += 1
                value |= UInt64(byte & 0x7F) << UInt64(shift)
                if byte < 0x80 { return Int(truncatingIfNeeded: value) }
            }
            throw [UInt8].damaged
        }
        var fields: [(field: Int, value: Value)] = []
        while offset < bytes.count {
            let tag = try varint()
            switch tag & 7 {
            case 0: fields.append((tag >> 3, .number(try varint())))
            case 1: offset += 8
            case 2:
                let size = try varint()
                guard size >= 0, size <= bytes.count - offset else { throw [UInt8].damaged }
                fields.append((tag >> 3, .data(Data(bytes[offset..<offset + size]))))
                offset += size
            case 5: offset += 4
            default: throw [UInt8].damaged
            }
        }
        return fields
    }
}

extension [(field: Int, value: Wire.Value)] {
    func number(_ field: Int) -> Int? {
        for case (field, .number(let value)) in self { return value }
        return nil
    }

    func data(_ field: Int) -> Data? {
        for case (field, .data(let value)) in self { return value }
        return nil
    }

    /// A repeated number, packed or not.
    func numbers(_ field: Int) -> [Int] {
        flatMap { entry -> [Int] in
            guard entry.field == field else { return [] }
            switch entry.value {
            case .number(let value): return [value]
            // Context types are small, one byte each.
            case .data(let packed): return packed.map(Int.init)
            }
        }
    }
}

private extension [UInt8] {
    /// The number format of the frames around SABR's messages: leading ones tell the length, the rest is little-endian.
    func umpNumber(at offset: inout Int) throws -> Int {
        guard offset < count else { throw Self.damaged }
        let first = self[offset]
        let extra = Swift.min((~first).leadingZeroBitCount, 4)
        guard extra < count - offset else { throw Self.damaged }
        let more = self[offset + 1..<offset + 1 + extra].reversed().reduce(0) { $0 << 8 | Int($1) }
        offset += 1 + extra
        // The longest form keeps nothing in its first byte.
        return extra == 4 ? more : more << (7 - extra) | Int(first) & (0x7F >> extra)
    }
}
