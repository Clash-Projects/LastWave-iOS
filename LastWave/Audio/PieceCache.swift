import CryptoKit
import Foundation

/// Media pieces on disk, oldest use dropped first. AVFoundation asks for the same bytes more than once.
actor PieceCache {
    static let shared = PieceCache(folder: .cachesDirectory.appending(path: "Media"), limit: 400_000_000)

    private let folder: URL
    private let limit: Int
    private var sizes: [String: Int] = [:]
    /// Least recently used first.
    private var order: [String] = []
    private(set) var total = 0

    init(folder: URL, limit: Int) {
        self.folder = folder
        self.limit = limit
        // Leftovers of an earlier run are not in `sizes`, so nothing would ever delete them.
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Hashed, because the address may carry a signature or token.
    static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func data(for key: String) -> Data? {
        guard sizes[key] != nil, let data = try? Data(contentsOf: folder.appending(path: key)) else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return data
    }

    func store(_ data: Data, for key: String) {
        guard sizes[key] == nil, (try? data.write(to: folder.appending(path: key))) != nil else { return }
        sizes[key] = data.count
        order.append(key)
        total += data.count
        while total > limit, order.count > 1 {
            let oldest = order.removeFirst()
            total -= sizes.removeValue(forKey: oldest) ?? 0
            try? FileManager.default.removeItem(at: folder.appending(path: oldest))
        }
    }
}
