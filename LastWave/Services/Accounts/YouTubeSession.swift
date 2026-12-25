import CryptoKit
import Foundation
import os

/// A signed-in YouTube Music session. The cookies are as good as a password: Keychain only, and sent to YouTube only.
struct YouTubeSession: Codable, Equatable, Sendable {
    var cookies: [String: String]
    /// The chosen channel, when it is not the login's own.
    var pageID: String?
    var userIndex = 0

    /// Nil when the cookies are not from a finished sign-in.
    init?(cookies: [String: String]) {
        guard Self.key(in: cookies) != nil, cookies["SID"] != nil || cookies["__Secure-3PSID"] != nil || cookies["__Secure-1PSID"] != nil
        else { return nil }
        self.cookies = cookies
    }

    private static func key(in cookies: [String: String]) -> String? {
        cookies["SAPISID"] ?? cookies["__Secure-3PAPISID"] ?? cookies["__Secure-1PAPISID"]
    }

    /// What YouTube's own site sends to prove that the page holds the cookies.
    func headers(origin: String, now: Date = .now) -> [String: String] {
        let time = Int(now.timeIntervalSince1970)
        let proof = Insecure.SHA1.hash(data: Data("\(time) \(Self.key(in: cookies) ?? "") \(origin)".utf8))
        var headers = [
            "Authorization": "SAPISIDHASH \(time)_\(proof.map { String(format: "%02x", $0) }.joined())",
            "Cookie": CookieText.header(cookies),
            "X-Goog-AuthUser": String(userIndex),
        ]
        headers["X-Goog-PageId"] = pageID
        return headers
    }
}

/// Lets the catalogue see the current session from any thread.
final class SessionBox: Sendable {
    private let session = OSAllocatedUnfairLock<YouTubeSession?>(initialState: nil)
    var current: YouTubeSession? {
        get { session.withLock { $0 } }
        set { session.withLock { $0 = newValue } }
    }
}
