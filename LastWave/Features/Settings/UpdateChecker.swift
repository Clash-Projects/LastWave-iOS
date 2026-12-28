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

    var autoCheckEnabled: Bool {
        didSet { UserDefaults.standard.set(autoCheckEnabled, forKey: Self.autoKey) }
    }

    private static let autoKey = "updates.autoCheck"
    private static let lastCheckKey = "updates.lastCheck"
    private static let cachedReleaseKey = "updates.cachedRelease"
    private static let endpoint = URL(string: "https://api.github.com/repos/leonfeeney1/LastWave-iOS/releases/latest")!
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
        if let data = UserDefaults.standard.data(forKey: Self.cachedReleaseKey),
           let release = try? JSONDecoder().decode(Release.self, from: data),
           Self.isNewer(release.version, than: currentVersion) {
            state = .available(release)
        }
    }

    /// Launch check: at most once a day, only when the toggle is on.
    func checkIfDue() async {
        guard autoCheckEnabled else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 24 * 60 * 60 else { return }
        await check()
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        downloadError = nil
        do {
            var request = URLRequest(url: Self.endpoint)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("LastWave", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                state = .failed(http.statusCode == 403
                    ? "GitHub rate limit reached. Try again in a while."
                    : "GitHub answered \(http.statusCode). Try again later.")
                return
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let release = try decoder.decode(Release.self, from: data)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
            if let cached = try? JSONEncoder().encode(release) {
                UserDefaults.standard.set(cached, forKey: Self.cachedReleaseKey)
            }
            state = Self.isNewer(release.version, than: currentVersion)
                ? .available(release) : .upToDate(release)
        } catch {
            state = .failed("Could not reach GitHub. Check your connection and try again.")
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
