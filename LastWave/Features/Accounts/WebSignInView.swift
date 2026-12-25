import SwiftUI
import WebKit

/// The service's own sign-in page. LastWave never sees the password, only the cookies the page ends up with.
struct WebSignInView: View {
    let service: MusicService
    let onConnected: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var isConnecting = false
    /// A new number loads the page afresh, without the cookies that didn't work.
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            ZStack {
                if let problem {
                    ContentUnavailableView {
                        Label("Couldn't Sign In", systemImage: "person.crop.circle.badge.exclamationmark")
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Try Again") {
                            self.problem = nil
                            attempt += 1
                        }
                        .prominentAction()
                    }
                } else {
                    SignInPage(service: service, onCookies: connect).id(attempt)
                    if isConnecting {
                        ProgressView("Signing In")
                            .controlSize(.large)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.waveBackground)
                    }
                }
            }
            .background(Color.waveBackground)
            .navigationTitle(service.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func connect(_ cookies: [String: String]) {
        guard !isConnecting else { return }
        isConnecting = true
        Task {
            do {
                try await services.accounts.connect(service, cookies: CookieText.header(cookies))
                onConnected()
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
            isConnecting = false
        }
    }
}

private struct SignInPage: UIViewRepresentable {
    let service: MusicService
    let onCookies: ([String: String]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(service: service, onCookies: onCookies) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Starts without old cookies and leaves none behind.
        configuration.websiteDataStore = .nonPersistent()
        // Google turns away pages that don't name a browser.
        configuration.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Mobile/15E148 Safari/604.1"
        let page = WKWebView(frame: .zero, configuration: configuration)
        page.navigationDelegate = context.coordinator
        page.uiDelegate = context.coordinator
        page.allowsBackForwardNavigationGestures = true
        configuration.websiteDataStore.httpCookieStore.add(context.coordinator)
        context.coordinator.page = page
        if let url = service.signInPage { page.load(URLRequest(url: url)) }
        return page
    }

    func updateUIView(_ page: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        weak var page: WKWebView?
        private let service: MusicService
        private let onCookies: ([String: String]) -> Void
        private var isDone = false

        init(service: MusicService, onCookies: @escaping ([String: String]) -> Void) {
            self.service = service
            self.onCookies = onCookies
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) { check() }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { check() }

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            // Links to other apps would end the sign-in halfway.
            let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
            return ["https", "http", "about", "blob", "data"].contains(scheme) ? .allow : .cancel
        }

        /// "Continue with Google" and the like open a window; here it takes over the page.
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        private func check() {
            guard !isDone, let page, let host = page.url?.host()?.lowercased() else { return }
            // Google sets the cookies one site after the other; YouTube Music is the last stop.
            if service == .youTube, host != "music.youtube.com" { return }
            Task {
                let cookies = await page.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard !isDone, let found = service.login(in: cookies) else { return }
                isDone = true
                page.stopLoading()
                onCookies(found)
            }
        }
    }
}

private extension MusicService {
    var signInPage: URL? {
        switch self {
        case .youTube: URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26app%3Ddesktop%26hl%3Den%26next%3Dhttps%253A%252F%252Fmusic.youtube.com%252F&hl=en")
        case .spotify: URL(string: "https://accounts.spotify.com/en/login")
        }
    }

    /// Nil until the sign-in is complete.
    func login(in cookies: [HTTPCookie]) -> [String: String]? {
        let domain = self == .youTube ? "youtube.com" : "spotify.com"
        let own = cookies.filter { $0.domain == domain || $0.domain.hasSuffix(".\(domain)") }
        let values = Dictionary(own.map { ($0.name, $0.value) }) { first, _ in first }
        switch self {
        case .youTube: return YouTubeSession(cookies: values) == nil ? nil : values
        case .spotify: return values["sp_dc"].map { ["sp_dc": $0] }
        }
    }
}
