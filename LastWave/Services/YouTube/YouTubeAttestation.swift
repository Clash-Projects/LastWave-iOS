import UIKit
import WebKit

/// Makes the "proof of origin" tokens without which YouTube stops some songs after a minute. Google's own script has
/// to run in a real browser engine for that, so a page nobody sees does it. It holds no account and keeps no cookies.
@MainActor
final class YouTubeAttestation: NSObject, WKNavigationDelegate {
    static let shared = YouTubeAttestation()

    private var page: WKWebView?
    private var proving: Task<Void, any Error>?
    private var visitor: String?
    private var validUntil = Date.distantPast
    /// How many proofs were made, to tell them apart.
    private var proofs = 0
    /// Whether the media hosts have taken a token of the current proof.
    private var isProven = false
    private var restUntil = Date.distantPast
    private var opening: CheckedContinuation<Void, any Error>?

    /// A token for one video that `isAccepted` has tried out. YouTube only believes about one proof in six that WebKit
    /// makes, and hands out useless tokens for the others without a word, so this goes on until one works.
    func token(for video: String, visitor: String, isAccepted: @Sendable (String) async -> Bool) async -> String? {
        for _ in 0..<5 {
            // iOS stops web pages in the background, so this would wait for nothing.
            guard Date.now > restUntil, UIApplication.shared.applicationState != .background else { return nil }
            do {
                if self.visitor != visitor || Date.now > validUntil {
                    if self.visitor != visitor { proving = nil }
                    self.visitor = visitor
                    let task = if let proving { proving } else { Task { try await prove(video, visitor) } }
                    proving = task
                    defer { if proving == task { proving = nil } }
                    try await task.value
                }
                let proof = proofs
                let token = try await run("return await lastwave.token(video)", ["video": video])
                if await isAccepted(token) {
                    if proof == proofs { isProven = true }
                    return token
                }
                // A proof that has worked before is not to blame.
                if isProven { return nil }
                if proof == proofs { validUntil = .distantPast }
            } catch {
                page = nil
                validUntil = .distantPast
                restUntil = .now + 60
                return nil
            }
        }
        restUntil = .now + 300
        return nil
    }

    private func prove(_ video: String, _ visitor: String) async throws {
        isProven = false
        proofs += 1
        if page == nil { try await open() }
        let answer = try await run("return String(await lastwave.prove(video, visitor))", ["video": video, "visitor": visitor])
        guard let seconds = Double(answer), seconds > 0 else { throw LastWaveError.badResponse("YouTube did not accept the proof.") }
        validUntil = .now + max(60, seconds - 600)
    }

    /// A page of YouTube's own that has no scripts, with ours in it.
    private func open() async throws {
        guard let script = Bundle.main.url(forResource: "attestation", withExtension: "js"), let address = URL(string: "https://www.youtube.com/robots.txt")
        else { throw URLError(.badURL) }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: try String(contentsOf: script, encoding: .utf8), injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        // Answers the EU consent page, which otherwise replaces every other.
        if let consent = HTTPCookie(properties: [.name: "SOCS", .value: "CAI", .domain: ".youtube.com", .path: "/", .secure: true]) {
            await configuration.websiteDataStore.httpCookieStore.setCookie(consent)
        }
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        page.navigationDelegate = self
        self.page = page
        try await withCheckedThrowingContinuation { continuation in
            opening = continuation
            page.load(URLRequest(url: address, timeoutInterval: 10))
        }
    }

    private func opened(_ result: Result<Void, any Error>) {
        opening?.resume(with: result)
        opening = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) { opened(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) { opened(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error) { opened(.failure(error)) }

    /// iOS took the page's process away, and with it the proof.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        page = nil
        validUntil = .distantPast
        opened(.failure(URLError(.cancelled)))
    }

    /// The page may be frozen at any moment, when the app leaves the screen, and then never answers.
    private func run(_ script: String, _ arguments: [String: String]) async throws -> String {
        guard let page else { throw URLError(.cancelled) }
        let answer = Answer()
        return try await withCheckedThrowingContinuation { continuation in
            answer.continuation = continuation
            page.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                answer.finish(result.map { $0 as? String ?? "" })
            }
            Task {
                try await Task.sleep(for: .seconds(20))
                answer.finish(.failure(URLError(.timedOut)))
            }
        }
    }

    @MainActor private final class Answer {
        var continuation: CheckedContinuation<String, any Error>?
        func finish(_ result: Result<String, any Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}
