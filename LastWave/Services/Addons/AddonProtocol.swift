import CryptoKit
import Foundation

struct AddonManifest: Sendable {
    struct Setting: Sendable {
        var key: String
        var defaultValue: String?
        var options: [String]
    }

    var name: String
    var version: String
    var resources: [String]
    var settings: [Setting]

    init(_ json: AddonJSON) {
        name = json["name"]?.text ?? json["id"]?.text ?? ""
        version = json["version"]?.text ?? ""
        resources = (json["resources"]?.list ?? []).compactMap { $0.text?.lowercased() }
        settings = (json["settings"]?.list ?? []).compactMap { setting in
            guard let key = setting["key"]?.text else { return nil }
            let options = (setting["options"]?.list ?? []).compactMap { ($0["value"] ?? $0).text }
            return Setting(key: key, defaultValue: setting["default"]?.text, options: options)
        }
    }

    var offersMusic: Bool { resources.isEmpty || resources.contains("search") || resources.contains("stream") }

    /// The addon's setting defaults, then our quality in its own words: an addon that does not know a word
    /// answers with its default, often a lossy one.
    static func query(for quality: AudioQuality, atmos: Bool, manifest: AddonManifest?) -> [(String, String)] {
        let settings = manifest?.settings ?? []
        var query = settings.compactMap { setting in setting.defaultValue.map { (setting.key, $0) } }
            .filter { $0.0 != "quality" && $0.0 != "atmos" }
        let choice = settings.first { $0.key == "quality" }
        let options = choice?.options ?? []
        let known = options.isEmpty ? nil : word(for: quality, in: options) ?? choice?.defaultValue
        query.append(("quality", known ?? quality.addonValue))
        query.append(("atmos", atmos ? "auto" : "none"))
        return query
    }

    /// Nil when the addon has no word for this quality or its nearest neighbour.
    static func word(for quality: AudioQuality, in options: [String]) -> String? {
        let tiers: [AudioQuality] = switch quality {
        case .hiRes: [.hiRes, .lossless]
        case .lossless: [.lossless, .hiRes]
        case .low, .high, .atmos: [quality]
        }
        for word in tiers.flatMap({ words[$0] ?? [] }) {
            if let option = options.first(where: { $0.lowercased().filter { $0.isLetter || $0.isNumber } == word }) {
                return option
            }
        }
        return nil
    }

    private static let words: [AudioQuality: [String]] = [
        .atmos: ["atmos", "dolbyatmos", "spatial"],
        .hiRes: ["hires", "hireslossless", "max", "24bit", "hiresflac"],
        .lossless: ["lossless", "flac", "cd", "16bit"],
        .high: ["high", "320", "320kbps", "mp3320"],
        .low: ["low", "96", "128", "normal", "datasaver"],
    ]
}

/// A search hit.
struct AddonTrack: Sendable {
    var id: String
    var song: SongIdentity
    var bitDepth: Int?
    var isHiRes = false
    var isAtmos = false
    var streamURL: URL?

    init?(_ json: AddonJSON) {
        guard let id = json["id"]?.text, let title = json["title"]?.text else { return nil }
        self.id = id
        song = SongIdentity(
            title: title,
            artist: json["artist"]?.text ?? "",
            album: json["album"]?.text ?? "",
            duration: json["duration"]?.number ?? 0
        )
        bitDepth = json.bitDepth
        isHiRes = (bitDepth ?? 0) > 16
        isAtmos = json.isAtmos
            || (json["audioModes"]?.list ?? []).contains { $0.text.map(Self.spatialWords.isFound) ?? false }
            || Self.atmosTitle.isFound(in: title)
        streamURL = (json["streamURL"] ?? json["streamUrl"])?.text.flatMap(URL.init(string:))
    }

    /// Accepts a bare list or one wrapped in an object.
    static func list(from json: AddonJSON) -> [AddonTrack] {
        let items = json.list ?? ["tracks", "data", "results", "items"].lazy.compactMap { json[$0]?.list }.first
        return (items ?? []).compactMap(AddonTrack.init)
    }

    private static let spatialWords = TextPattern("360|spatial", ignoringCase: true)
    private static let atmosTitle = TextPattern(#"\bdolby\b|\batmos\b|\bspatial\b|360\s*reality|sony\s*360"#, ignoringCase: true)
}

/// A `/stream` answer.
struct AddonAnswer: Sendable {
    var hybrid: HybridPlan?
    /// Direct addresses in order of preference.
    var urls: [URL]
    var format: String
    var codec: String
    var bitDepth: Int?
    var sampleRate: Double?
    /// Bits per second.
    var bitrate: Int?
    var isAtmos: Bool
    /// The addon itself calls this a lossy quality.
    var isMarkedLossy: Bool
    /// A DASH manifest address, when the answer is one iOS cannot play as-is.
    var dashURL: URL?
    /// An inline DASH manifest, when the addon sends the XML itself.
    var manifestXML: String?

    /// Nil for the known prank files that some addons answer with.
    init?(_ root: AddonJSON) {
        let json = [root["stream"], root["data"]].compactMap { $0 }.first { $0.isContainer } ?? root
        let addresses = ["url", "directUrl", "streamUrl", "downloadUrl", "mediaUrl"].compactMap { json[$0]?.text }
        let everything = (addresses + [json["dataUrl"]?.text, json["manifestXml"]?.text].compactMap { $0 }).joined(separator: " ")
        guard !Self.decoy.isFound(in: everything) else { return nil }

        hybrid = json["hybrid"].flatMap(HybridPlan.init)
        urls = addresses.compactMap { URL(string: $0) }
        format = json["format"]?.text?.lowercased() ?? ""
        codec = json["codec"]?.text?.lowercased() ?? ""
        bitDepth = json.bitDepth ?? root.bitDepth
        sampleRate = json.sampleRate ?? root.sampleRate
        bitrate = json["bitrate"]?.number.flatMap { value in
            // Some addons send kbps.
            (1...100_000_000).contains(value) ? Int(value <= 10_000 ? value * 1_000 : value) : nil
        }
        isAtmos = json.isAtmos
        manifestXML = json["manifestXml"]?.text
        let formatValue = format
        dashURL = urls.first { url in
            let path = url.path.lowercased()
            return path.hasSuffix(".mpd") || path.contains("/mpd") || formatValue.contains("dash")
        }
        isMarkedLossy = ["quality", "audioQuality"].contains { ["high", "low"].contains(json[$0]?.text?.lowercased()) }
    }

    private static let decoy = TextPattern("pranks-cdn|definatelynagato", ignoringCase: true)
}

extension HybridPlan {
    /// Nil unless the plan can be fetched and decrypted.
    init?(_ json: AddonJSON) {
        func range(_ json: AddonJSON?) -> HybridRange? {
            guard let start = json?["start"]?.number.flatMap(Int64.init(exactly:)),
                  let end = json?["end"]?.number.flatMap(Int64.init(exactly:)),
                  start >= 0, end >= start
            else { return nil }
            return HybridRange(start: start, end: end)
        }
        let list = json["ranges"]?.list ?? []
        let ranges = list.compactMap { range($0) }
        let isEncrypted = json["encrypted"]?.isTrue ?? false
        let key = json["key"]?.text ?? ""
        guard let url = json["cdnUrl"]?.text.flatMap(URL.init(string:)), url.scheme?.lowercased() == "https",
              let initRange = range(json["initRange"]),
              !ranges.isEmpty, ranges.count == list.count,
              // Addons have sent keys with a byte missing. Another version of the song may have a whole one.
              !isEncrypted || CencDecryptor.bytes(hex: key)?.count == 16
        else { return nil }
        self.init(
            cdnUrl: url,
            initRange: initRange,
            ranges: ranges,
            key: key,
            ivSize: json["ivSize"]?.number.flatMap(Int.init(exactly:)) ?? 16,
            constantIv: json["constantIv"]?.text ?? "",
            encrypted: isEncrypted
        )
    }
}

enum AddonAddress {
    /// Turns whatever a person pastes into the addon's base address.
    static func base(from pasted: String) throws -> URL {
        let invisible = CharacterSet.controlCharacters.union(.whitespacesAndNewlines).union(CharacterSet(charactersIn: "\u{FEFF}"))
        var text = String(String.UnicodeScalarView(pasted.unicodeScalars.filter { !invisible.contains($0) }))
        guard !text.isEmpty else { throw LastWaveError.invalidInput("Paste an addon address first.") }
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, host.contains(".") else {
            throw LastWaveError.invalidInput("That doesn't look like an addon address.")
        }
        guard parts.scheme?.lowercased() == "https" else {
            throw LastWaveError.invalidInput("Addon addresses must start with https://.")
        }
        parts.scheme = "https"
        parts.host = host.lowercased()
        parts.query = nil
        parts.fragment = nil

        var path = trimmingSlashes(parts.percentEncodedPath)
        for ending in ["/manifest.json", "/manifest", "/search", "/stream"] where path.lowercased().hasSuffix(ending) {
            path = trimmingSlashes(String(path.dropLast(ending.count)))
            break
        }
        parts.percentEncodedPath = path
        guard let url = parts.url else { throw LastWaveError.invalidInput("That doesn't look like an addon address.") }
        return url
    }

    private static func trimmingSlashes(_ path: String) -> String {
        String(path.reversed().drop { $0 == "/" }.reversed())
    }
}

enum AddonSignature {
    /// Empty without a secret, or when the address holds no token (`/a/<token>/`).
    static func headers(for url: URL, method: String = "GET", secret: String?, at date: Date = .now) -> [String: String] {
        let path = url.path(percentEncoded: true)
        guard let secret, !secret.isEmpty, let mark = path.range(of: "/a/") else { return [:] }
        let token = path[mark.upperBound...].prefix { $0 != "/" }
        guard !token.isEmpty else { return [:] }
        let timestamp = String(Int(date.timeIntervalSince1970))
        let message = "\(timestamp)\n\(method.uppercased())\n\(path)\n\(token)"
        let code = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(secret.utf8)))
        return ["X-LW-TS": timestamp, "X-LW-Sign": code.map { String(format: "%02x", $0) }.joined()]
    }
}
