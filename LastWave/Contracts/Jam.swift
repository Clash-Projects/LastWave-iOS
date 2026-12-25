import Foundation
import Observation

/// A song as rooms pass it around.
struct JamSong: Hashable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String?
    var artworkURL: URL?
    var duration: TimeInterval?
}

struct JamMember: Hashable, Identifiable, Sendable {
    var id: String
    var name: String
}

struct JamMessage: Hashable, Identifiable, Sendable {
    var id: String
    var senderID: String
    var sender: String
    var text: String
    var date: Date
    /// What it answers.
    var quote: String?
}

struct JamRoom: Hashable, Sendable {
    var code: String
    /// Only the rooms that are always there have one.
    var name = ""
    var userID: String
    var hostID: String
    var cohostID = ""
    /// Everybody may choose the music, not only the hosts.
    var isOpen: Bool
    /// Runs day and night, on its own or led by a host.
    var isStation = false
    var members: [JamMember] = []
    var upNext: [JamSong] = []

    var isMainHost: Bool { userID == hostID }
    var isHost: Bool { isMainHost || userID == cohostID }
    var canControl: Bool { isHost || isOpen && !isStation }
}

enum JamState: Equatable, Sendable {
    case idle, joining
    case active(JamRoom)
    case failed(String)
}

struct JamStation: Hashable, Identifiable, Sendable {
    var id: String
    var title: String

    static let all = [JamStation(id: "INDIA", title: "India"), JamStation(id: "WORLD", title: "International")]
}

/// Listening together. Implemented by `JamSession`.
@MainActor
protocol JamProviding: AnyObject, Observable {
    var state: JamState { get }
    /// Oldest first.
    var messages: [JamMessage] { get }
    /// Why the room refused something.
    var notice: String? { get }

    func start(as name: String, isOpen: Bool)
    /// `code` may be an invitation link.
    func join(_ code: String, as name: String)
    func leave()
    func send(_ text: String, replyingTo message: JamMessage.ID?)
    func setOpen(_ isOpen: Bool)
    func setCohost(_ member: JamMember.ID, _ isCohost: Bool)
    /// How many are in the stations, by code; empty when nobody answers.
    func listeners() async -> [String: Int]
}

extension JamProviding {
    var room: JamRoom? { if case .active(let room) = state { room } else { nil } }
}

enum JamLink {
    static func invitation(to code: String) -> URL? { URL(string: "https://jam.clashgram.org/?code=\(code)") }

    /// The code in a link, or what was typed.
    static func code(in text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = text.range(of: "code=", options: .caseInsensitive)?.upperBound ?? text.startIndex
        return String(text[start...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }).uppercased()
    }
}
