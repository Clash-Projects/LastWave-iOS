import Foundation

/// A link to a playlist on one of the services that can be read without a login.
enum PlaylistLink: Equatable, Sendable {
    case youTube(id: String)
    case spotify(id: String)
    case appleMusic(URL)
    /// Leads to one of the others.
    case short(URL)

    /// Finds the link in what people paste, which often has a sentence around it.
    init?(_ text: String) {
        if let match = text.firstMatch(of: /spotify:playlist:([A-Za-z0-9]{16,30})/) {
            self = .spotify(id: String(match.output.1))
            return
        }
        guard let match = text.firstMatch(of: /(?:https?:\/\/)?((?:[a-z0-9\-]+\.)+(?:com|be|link)\/[^\s"<>]+)/.ignoresCase()),
              let url = URL(string: "https://\(match.output.1)"), let host = url.host()?.lowercased() else { return nil }
        let parts = url.pathComponents
        switch host {
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            guard var id = items?.first(where: { $0.name == "list" })?.value else { return nil }
            if id.hasPrefix("VL") { id.removeFirst(2) }
            guard id.count >= 2, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }) else { return nil }
            self = .youTube(id: id)
        case "open.spotify.com", "play.spotify.com":
            guard let index = parts.firstIndex(of: "playlist"), parts.indices.contains(index + 1),
                  parts[index + 1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            self = .spotify(id: parts[index + 1])
        case "music.apple.com":
            guard parts.contains("playlist") else { return nil }
            self = .appleMusic(url)
        case "spotify.link", "spotify.app.link": self = .short(url)
        default: return nil
        }
    }

    /// The song a YouTube address or a bare video ID stands for.
    static func videoID(in text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        func isID(_ text: Substring) -> Bool {
            text.count == 11 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }
        }
        guard let host = URL(string: text)?.host()?.lowercased() else {
            // Eleven letters can be a word, so a bare ID has to look like one.
            return isID(text[...]) && text.contains(where: \.isNumber) && text.contains(where: \.isUppercase) ? text : nil
        }
        guard host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        return text.firstMatch(of: /(?:[?&]v=|youtu\.be\/|\/shorts\/|\/embed\/)([A-Za-z0-9_\-]{11})/).map { String($0.output.1) }
    }
}
