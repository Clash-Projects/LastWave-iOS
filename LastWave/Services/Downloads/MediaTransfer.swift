import Foundation

/// Fetches one media file to disk.
struct MediaTransfer: Sendable {
    typealias Progress = @Sendable (Double) -> Void

    /// Arguments: address, headers, destination, whether cellular may be used, progress.
    var run: @Sendable (URL, [String: String], URL, Bool, @escaping Progress) async throws -> Void

    static let live = MediaTransfer { address, headers, destination, allowsCellular, progress in
        var request = URLRequest(url: address, timeoutInterval: 30)
        request.allowsCellularAccess = allowsCellular
        // A compressed answer would make the reported length wrong.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        let host = address.host()?.lowercased() ?? ""
        if host == "googlevideo.com" || host.hasSuffix(".googlevideo.com") {
            try await inRanges(request, to: destination, progress: progress, fetch: fetch)
        } else {
            let (file, response) = try await session.download(for: request, delegate: ProgressRelay(progress))
            try check(response, expecting: 200...200)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: file, to: destination)
        }
    }

    /// googlevideo slows long open-ended requests to a crawl and refuses some of them, so it is asked for
    /// short ranges one after another.
    static func inRanges(
        _ request: URLRequest, to destination: URL, size: Int64 = 512 * 1024, progress: Progress, fetch: ServiceFetch
    ) async throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        var start: Int64 = 0
        var total = Int64.max
        while start < total {
            var request = request
            request.setValue("bytes=\(start)-\(min(start + size, total) - 1)", forHTTPHeaderField: "Range")
            let (data, response) = try await fetch(request)
            try check(response, expecting: 206...206)
            guard let range = response.value(forHTTPHeaderField: "Content-Range").flatMap(contentRange.firstMatch),
                  Int64(range[1]) == start, let length = Int64(range[2]), length > 0,
                  !data.isEmpty, start + Int64(data.count) <= length, total == .max || total == length
            else { throw LastWaveError.badResponse("The server sent the wrong part of the file.") }
            total = length
            try file.write(contentsOf: data)
            start += Int64(data.count)
            progress(Double(start) / Double(total))
        }
    }

    private static let contentRange = TextPattern(#"^\s*bytes\s+(\d+)-\d+/(\d+)"#, ignoringCase: true)

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private static let fetch: ServiceFetch = { request in
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw LastWaveError.badResponse("The server sent an unreadable answer.")
        }
        return (data, response)
    }

    private static func check(_ response: URLResponse, expecting codes: ClosedRange<Int>) throws {
        guard let response = response as? HTTPURLResponse else { return }
        guard codes.contains(response.statusCode) else { throw LastWaveError.http(status: response.statusCode) }
    }

    /// Extension for a file iOS can play, read from its first bytes; nil for error pages, Ogg and WebM.
    static func fileExtension(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return nil }
        let bytes = [UInt8](head)
        if bytes.starts(with: Array("fLaC".utf8)) { return "flac" }
        if bytes[4..<8].elementsEqual(Array("ftyp".utf8)) { return "m4a" }
        if bytes.starts(with: Array("ID3".utf8)) { return "mp3" }
        if bytes.starts(with: Array("RIFF".utf8)) { return "wav" }
        guard bytes[0] == 0xFF else { return nil }
        // Both start with a sync word; the layer bits are zero in AAC only.
        if bytes[1] & 0xF6 == 0xF0 { return "aac" }
        return bytes[1] & 0xE0 == 0xE0 ? "mp3" : nil
    }
}

/// The async download call reports no progress of its own, so this watches the task it creates.
private final class ProgressRelay: NSObject, URLSessionTaskDelegate, Sendable {
    private let progress: MediaTransfer.Progress

    init(_ progress: @escaping MediaTransfer.Progress) {
        self.progress = progress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let progress = progress
        let watch = task.progress.observe(\.fractionCompleted) { observed, _ in progress(observed.fractionCompleted) }
        // The watch must live as long as the task.
        objc_setAssociatedObject(task, Unmanaged.passUnretained(self).toOpaque(), watch, .OBJC_ASSOCIATION_RETAIN)
    }
}
