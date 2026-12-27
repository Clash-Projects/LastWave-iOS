import Foundation

struct HybridFileWriter: HybridFileWriting {
    var session = RangeFetcher.session

    func write(_ plan: HybridPlan, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let http = RangeFetcher(url: plan.cdnUrl, session: session)
        try await write(.hybrid(plan, over: http), over: http, to: destination, progress: progress)
    }

    func write(_ plan: DashPlan, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let http = RangeFetcher(url: plan.initialization, session: session)
        try await write(.dash(plan), over: http, to: destination, progress: progress)
    }

    func write(_ plan: SabrPlan, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let http = RangeFetcher(plan)
        try await write(.progressive(over: http), over: http, to: destination, progress: progress)
    }

    private func write(
        _ layout: MediaLayout, over http: RangeFetcher, to destination: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let partial = destination.appendingPathExtension("part")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try Data(layout.header).write(to: partial)
            let file = try FileHandle(forWritingTo: partial)
            defer { try? file.close() }
            var written = Int64(try file.seekToEnd())
            for start in stride(from: 0, to: layout.pieces.count, by: 6) {
                let batch = layout.pieces[start..<min(start + 6, layout.pieces.count)]
                let parts = try await withThrowingTaskGroup(of: (Int64, Data).self) { group in
                    for piece in batch { group.addTask { (piece.offset, try await layout.fetch(piece, over: http)) } }
                    var parts: [Int64: Data] = [:]
                    for try await (offset, data) in group { parts[offset] = data }
                    return parts
                }
                for piece in batch {
                    guard let data = parts[piece.offset] else { throw [UInt8].damaged }
                    try file.write(contentsOf: data)
                    written += Int64(data.count)
                    progress(Double(written) / Double(layout.length))
                }
            }
            try file.synchronize()
            try Task.checkCancellation()
            // Replaces an older file in one step, so nobody ever sees half a song.
            guard rename(partial.path(percentEncoded: false), destination.path(percentEncoded: false)) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
}
