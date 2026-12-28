import SwiftUI

/// Checks the leonfeeney1 fork's GitHub releases for a newer LastWave and
/// downloads the IPA in-app. iOS cannot sideload directly, so the downloaded
/// file is handed to the share sheet for ESign.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    struct Release: Codable, Equatable {
        struct Asset: Codable, Equatable {
            let name: String
            let browserDownloadURL: URL
            let size: Int64

            enum CodingKeys: String, CodingKey {
                case name, size
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let name: String?
        let body: String?
        let htmlURL: URL
        let publishedAt: Date?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case name, body, assets
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case publishedAt = "published_at"
        }

        var version: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }
        var ipa: Asset? { assets.first { $0.name.lowercased().hasSuffix(".ipa") } }
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(Release)
        case available(Release)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var downloadProgress: Double?
    private(set) var downloadedIPA: URL?
    private(set) var downloadError: String?
    private(set) var notice: String?

    var autoCheckEnabled: Bool {
        didSet { UserDefaults.standard.set(autoCheckEnabled, forKey: Self.autoKey) }
    }

    private static let autoKey = "updates.autoCheck"
    private static let lastCheckKey = "updates.lastCheck"
    private static let cachedReleaseKey = "updates.cachedRelease"
    /// Primary source: the releases Atom feed. It is served by github.com,
    /// not api.github.com, so it does not count against the unauthenticated
    /// API limit (60 requests/hour per IP, shared across carrier NAT).
    private static let feedEndpoint = URL(string: "https://github.com/leonfeeney1/LastWave-iOS/releases.atom")!
    /// Fallback only, used if the feed cannot be read.
    private static let apiEndpoint = URL(string: "https://api.github.com/repos/leonfeeney1/LastWave-iOS/releases/latest")!
    private static let feedETagKey = "updates.feedETag"
    private static let apiETagKey = "updates.apiETag"
    private static let throttle: TimeInterval = 6 * 60 * 60
    static let forkURL = URL(string: "https://github.com/leonfeeney1/LastWave-iOS")!
    static let releasesURL = URL(string: "https://github.com/leonfeeney1/LastWave-iOS/releases")!

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    var availableRelease: Release? {
        if case .available(let release) = state { return release }
        return nil
    }

    private init() {
        autoCheckEnabled = UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true
        if let release = Self.cachedRelease() {
            state = Self.isNewer(release.version, than: currentVersion)
                ? .available(release) : .upToDate(release)
        }
    }

    /// Launch check: at most once per throttle window, only when the toggle is on.
    func checkIfDue() async {
        guard autoCheckEnabled else { return }
        guard !recentlyChecked else { return }
        await check(force: true)
    }

    private var recentlyChecked: Bool {
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        return last > 0 && Date().timeIntervalSince1970 - last < Self.throttle
    }

    private static func cachedRelease() -> Release? {
        guard let data = UserDefaults.standard.data(forKey: cachedReleaseKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Release.self, from: data)
    }

    func check(force: Bool = false) async {
        guard state != .checking else { return }
        // Manual taps inside the window reuse the saved result instead of
        // hitting GitHub again.
        if !force, recentlyChecked, Self.cachedRelease() != nil {
            notice = "Checked recently — showing the saved result. A fresh check runs automatically within a few hours."
            return
        }
        state = .checking
        downloadError = nil
        notice = nil
        do {
            let release = try await fetchFromFeed()
            apply(release)
        } catch UpdateError.notModified {
            if let cached = Self.cachedRelease() { apply(cached) } else { await checkViaAPI() }
        } catch {
            await checkViaAPI()
        }
    }

    private func apply(_ release: Release) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let cached = try? encoder.encode(release) {
            UserDefaults.standard.set(cached, forKey: Self.cachedReleaseKey)
        }
        state = Self.isNewer(release.version, than: currentVersion)
            ? .available(release) : .upToDate(release)
    }

    private enum UpdateError: Error { case notModified, badResponse }

    /// Reads the latest entry from the Atom feed and builds the IPA asset
    /// URL from the release naming pattern, sizing it with a HEAD request.
    private func fetchFromFeed() async throws -> Release {
        var request = URLRequest(url: Self.feedEndpoint)
        request.setValue("LastWave", forHTTPHeaderField: "User-Agent")
        if let etag = UserDefaults.standard.string(forKey: Self.feedETagKey) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.badResponse }
        if http.statusCode == 304 { throw UpdateError.notModified }
        guard http.statusCode == 200, let entry = AtomFeedParser.parse(data) else {
            throw UpdateError.badResponse
        }
        if let etag = http.value(forHTTPHeaderField: "ETag") {
            UserDefaults.standard.set(etag, forKey: Self.feedETagKey)
        }
        let version = entry.tag.hasPrefix("v") ? String(entry.tag.dropFirst()) : entry.tag
        let assetName = "LastWave-\(version).ipa"
        let assetURL = URL(string: "https://github.com/leonfeeney1/LastWave-iOS/releases/download/\(entry.tag)/\(assetName)")!
        var assets: [Release.Asset] = []
        if let size = try? await headSize(of: assetURL) {
            assets = [Release.Asset(name: assetName, browserDownloadURL: assetURL, size: size)]
        }
        return Release(tagName: entry.tag, name: entry.title, body: entry.notes,
                       htmlURL: entry.link, publishedAt: entry.updated, assets: assets)
    }

    private func headSize(of url: URL) async throws -> Int64 {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue("LastWave", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError.badResponse
        }
        return max(response.expectedContentLength, 0)
    }

    /// API fallback with ETag caching: a 304 costs no rate-limit budget and
    /// reuses the saved release.
    private func checkViaAPI() async {
        do {
            var request = URLRequest(url: Self.apiEndpoint)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("LastWave", forHTTPHeaderField: "User-Agent")
            if let etag = UserDefaults.standard.string(forKey: Self.apiETagKey) {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw UpdateError.badResponse }
            if http.statusCode == 304, let cached = Self.cachedRelease() {
                apply(cached)
                return
            }
            if http.statusCode == 403 || http.statusCode == 429 {
                fail("GitHub is busy right now — the shared network limit was reached. Nothing is wrong with the app; try again in a little while.")
                return
            }
            guard http.statusCode == 200 else {
                fail("GitHub answered \(http.statusCode). Try again later.")
                return
            }
            if let etag = http.value(forHTTPHeaderField: "ETag") {
                UserDefaults.standard.set(etag, forKey: Self.apiETagKey)
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            apply(try decoder.decode(Release.self, from: data))
        } catch {
            fail("Could not reach GitHub. Check your connection and try again.")
        }
    }

    /// On failure, keep showing the saved result when there is one.
    private func fail(_ message: String) {
        if let cached = Self.cachedRelease() {
            state = Self.isNewer(cached.version, than: currentVersion)
                ? .available(cached) : .upToDate(cached)
            notice = message
        } else {
            state = .failed(message)
        }
    }

    func downloadIPA() async {
        guard let release = availableRelease, let asset = release.ipa, downloadProgress == nil else { return }
        downloadError = nil
        downloadedIPA = nil
        downloadProgress = 0
        do {
            var request = URLRequest(url: asset.browserDownloadURL)
            request.setValue("LastWave", forHTTPHeaderField: "User-Agent")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw URLError(.badServerResponse)
            }
            let total = response.expectedContentLength > 0 ? response.expectedContentLength : asset.size
            var data = Data()
            data.reserveCapacity(Int(min(total, 64_000_000)))
            var sinceUpdate: Int64 = 0
            for try await byte in bytes {
                data.append(byte)
                sinceUpdate += 1
                if sinceUpdate >= 262_144 {
                    sinceUpdate = 0
                    downloadProgress = total > 0 ? min(Double(data.count) / Double(total), 1) : nil
                }
            }
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Updates", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent("LastWave-\(release.version).ipa")
            try? FileManager.default.removeItem(at: destination)
            try data.write(to: destination, options: .atomic)
            downloadedIPA = destination
        } catch {
            downloadError = "Download failed. Check your connection and try again."
        }
        downloadProgress = nil
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int] {
            version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let new = parts(candidate)
        let old = parts(current)
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}

/// Shown at the top of Settings when the launch check found a newer release.
struct UpdateBanner: View {
    private var checker: UpdateChecker { .shared }

    var body: some View {
        if let release = checker.availableRelease {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.waveAccent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update Available").waveFont(.label)
                    Text("LastWave \(release.version) is out. See About below to download it.")
                        .font(.footnote)
                        .foregroundStyle(Color.waveSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.waveAccent.opacity(0.14), in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(Color.waveAccent.opacity(0.35), lineWidth: 1)
            )
        }
    }
}

/// About: version, the fork this build updates from, and Check for Updates.
struct AboutSection: View {
    private var checker: UpdateChecker { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("About")
            VStack(alignment: .leading, spacing: 16) {
                header
                status
                actions
                Divider()
                Toggle("Check for Updates Automatically", isOn: Binding(
                    get: { checker.autoCheckEnabled },
                    set: { checker.autoCheckEnabled = $0 }
                )).waveToggle()
                links
            }
            .waveCard()
            Text("LastWave is free software under the GNU General Public License, version 3. It comes with no warranty. Settings folders, Siri shortcuts, vocal cut and backup ideas adapted from K007-K/BitChord (GPL-3.0).")
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Color.waveOnAccent)
                .frame(width: 56, height: 56)
                .background(
                    LinearGradient(colors: [Color.waveAccent, Color.waveAccent.opacity(0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 16, style: .continuous)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("LastWave").waveFont(.section)
                Text("Version \(checker.currentVersion) (\(checker.currentBuild))")
                    .foregroundStyle(Color.waveSecondary)
                Text("leonfeeney1/LastWave-iOS fork")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch checker.state {
        case .idle:
            Text("Updates come from the leonfeeney1 fork on GitHub.")
                .font(.footnote).foregroundStyle(Color.waveSecondary)
        case .checking:
            HStack(spacing: 10) {
                ProgressView()
                Text("Checking GitHub for updates…").foregroundStyle(Color.waveSecondary)
            }
        case .upToDate(let release):
            Label("You're up to date — \(release.version) is the latest release.",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.waveSecondary)
        case .available(let release):
            VStack(alignment: .leading, spacing: 8) {
                Label("LastWave \(release.version) is available", systemImage: "arrow.down.circle.fill")
                    .waveFont(.label)
                    .foregroundStyle(Color.waveAccent)
                HStack(spacing: 6) {
                    if let date = release.publishedAt {
                        Text(date, format: .dateTime.day().month().year())
                    }
                    if let ipa = release.ipa {
                        Text("·")
                        Text(ipa.size, format: .byteCount(style: .file))
                    }
                }
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
                if let notes = release.body, !notes.isEmpty {
                    DisclosureGroup("Release Notes") {
                        Text(notes)
                            .font(.footnote)
                            .foregroundStyle(Color.waveSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                    .font(.footnote.weight(.semibold))
                }
                Text("iOS can't install sideloaded apps directly. Download the IPA here, then share it to ESign (merge entitlements) to install.")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
        }
        if let notice = checker.notice {
            Label(notice, systemImage: "clock.arrow.circlepath")
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
        }
        if let downloadError = checker.downloadError {
            Label(downloadError, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(Color.waveSecondary)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if let progress = checker.downloadProgress {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress)
                    .tint(Color.waveAccent)
                Text("Downloading IPA… \(progress, format: .percent.precision(.fractionLength(0)))")
                    .font(.footnote)
                    .foregroundStyle(Color.waveSecondary)
            }
        } else if let ipa = checker.downloadedIPA {
            VStack(alignment: .leading, spacing: 10) {
                Label("IPA downloaded", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.waveAccent)
                ShareLink(item: ipa) {
                    Label("Share IPA to ESign", systemImage: "square.and.arrow.up")
                }
                .prominentAction()
            }
        } else {
            HStack(spacing: 10) {
                if checker.availableRelease?.ipa != nil {
                    Button {
                        Task { await checker.downloadIPA() }
                    } label: {
                        Label("Download IPA", systemImage: "arrow.down.circle.fill")
                    }
                    .prominentAction()
                }
                Button {
                    Task { await checker.check() }
                } label: {
                    Label(checker.state == .checking ? "Checking…" : "Check for Updates",
                          systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(WavePillStyle(isProminent: checker.availableRelease == nil))
                .disabled(checker.state == .checking)
            }
        }
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: 12) {
            aboutLink("Fork on GitHub", url: UpdateChecker.forkURL)
            aboutLink("All Releases", url: UpdateChecker.releasesURL)
            aboutLink("Upstream Source", url: URL(string: "https://github.com/Clash-Projects/LastWave-iOS")!)
            aboutLink("License", url: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
            aboutLink("Google Sans Flex License", url: URL(string: "https://openfontlicense.org")!)
        }
    }

    private func aboutLink(_ title: String, url: URL) -> some View {
        Link(destination: url) {
            HStack {
                Text(title)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.bold())
                    .foregroundStyle(Color.waveSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Minimal Atom parser for the GitHub releases feed: first entry only.
private final class AtomFeedParser: NSObject, XMLParserDelegate {
    struct Entry {
        let tag: String
        let title: String?
        let notes: String?
        let link: URL
        let updated: Date?
    }

    private var inEntry = false
    private var finished = false
    private var text = ""
    private var title: String?
    private var content: String?
    private var link: URL?
    private var updated: Date?

    static func parse(_ data: Data) -> Entry? {
        let parser = AtomFeedParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        guard let link = parser.link else { return nil }
        let tag = link.lastPathComponent
        guard !tag.isEmpty, tag != "releases" else { return nil }
        return Entry(tag: tag, title: parser.title,
                     notes: parser.content.map(plainText), link: link,
                     updated: parser.updated)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        guard !finished else { return }
        if elementName == "entry" { inEntry = true }
        guard inEntry else { return }
        text = ""
        if elementName == "link", attributeDict["rel"] == "alternate",
           let href = attributeDict["href"] {
            link = URL(string: href)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inEntry, !finished else { return }
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        guard inEntry, !finished else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "title": if title == nil { title = value }
        case "content": content = text
        case "updated":
            let formatter = ISO8601DateFormatter()
            updated = formatter.date(from: value)
        case "entry":
            finished = true
            parser.abortParsing()
        default: break
        }
        text = ""
    }

    /// Feed content is escaped HTML; flatten it to readable plain text.
    private static func plainText(_ html: String) -> String {
        var text = html
        let breaks = ["</p>", "</li>", "</h1>", "</h2>", "</h3>", "<br>", "<br/>"]
        for tag in breaks { text = text.replacingOccurrences(of: tag, with: "\n") }
        text = text.replacingOccurrences(of: "<li>", with: "• ")
        if let regex = try? NSRegularExpression(pattern: "<[^>]+>") {
            text = regex.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
                        "&#39;": "'", "&apos;": "'", "&nbsp;": " "]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var result: [String] = []
        for line in lines where !(line.isEmpty && result.last?.isEmpty == true) {
            result.append(line)
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
