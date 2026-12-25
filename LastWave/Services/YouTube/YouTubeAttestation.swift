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
    private var restUntil = Date.distantPast
    private var opening: CheckedContinuation<Void, any Error>?

    /// A token for one video; nil when YouTube doesn't accept the proof.
    func token(for video: String, visitor: String) async -> String? {
        // iOS stops web pages in the background, so this would wait for nothing.
        guard Date.now > restUntil, UIApplication.shared.applicationState != .background else { return nil }
        do {
            if self.visitor != visitor || Date.now > validUntil || page == nil {
                if self.visitor != visitor { proving = nil }
                self.visitor = visitor
                let task = if let proving { proving } else { Task { try await prove(video, visitor) } }
                proving = task
                defer { if proving == task { proving = nil } }
                try await task.value
            }
            return try await run("return await lastwave.token(video)", ["video": video])
        } catch {
            page = nil
            validUntil = .distantPast
            restUntil = .now + 60
            return nil
        }
    }

    private func prove(_ video: String, _ visitor: String) async throws {
        try await open()
        guard let seconds = Double(try await run("return String(await lastwave.prove(video, visitor))", ["video": video, "visitor": visitor])), seconds > 0 else { throw LastWaveError.badResponse("YouTube did not accept the proof.") }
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
        // A web view's own name lacks the browser's, and YouTube then hands out proofs that its media hosts refuse.
        page.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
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
