import Foundation
import JavaScriptCore

/// YouTube locks some addresses with functions that hide in its player script and change every few days.
/// This runs the script in an engine of its own, without network or anything of the app's, and calls them.
actor YouTubePlayerScript {
    private let transport: HTTPTransport
    private let folder: URL
    private var path: String?
    private var loading: Task<Loaded, any Error>?

    /// Not touched outside this actor after loading.
    private struct Loaded: @unchecked Sendable {
        var functions: JSValue
        var timestamp: Int
    }

    init(transport: HTTPTransport, folder: URL = .cachesDirectory.appending(path: "Player")) {
        self.transport = transport
        self.folder = folder
    }

    /// The number a player request must carry so that its answer fits this script.
    func timestamp(at path: String) async throws -> Int { try await script(at: path).timestamp }

    /// The address with its locks opened. `cipher` comes instead of a plain `url` when it is also signed.
    func open(url: String?, cipher: String?, at path: String) async throws -> URL {
        let functions = try await script(at: path).functions
        var address = url ?? ""
        if let cipher {
            let fields = URLComponents(string: "?" + cipher)
            func field(_ name: String) -> String? { fields?.queryItems?.first { $0.name == name }?.value }
            guard let locked = field("s"), let plain = field("url") else { throw Self.unreadable }
            address = plain + "&\(field("sp") ?? "signature")=" + Self.escaped(try Self.call("signature", locked, in: functions))
        }
        guard var parts = URLComponents(string: address) else { throw Self.unreadable }
        // Without this one the server sends at a crawl, or not at all.
        if let index = parts.percentEncodedQueryItems?.firstIndex(where: { $0.name == "n" }), let value = parts.queryItems?[index].value {
            parts.percentEncodedQueryItems?[index].value = Self.escaped(try Self.call("pace", value, in: functions))
        }
        guard let opened = parts.url, SabrSession.isAllowed(opened) else { throw Self.unreadable }
        return opened
    }

    private static let unreadable = LastWaveError.badResponse("YouTube's player could not be read.")

    private static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.~"))) ?? text
    }

    private static func call(_ name: String, _ value: String, in functions: JSValue) throws -> String {
        guard let answer = functions.invokeMethod(name, withArguments: [value]), answer.isString, let text = answer.toString(), text.count > 4, text != value
        else { throw unreadable }
        return text
    }

    // MARK: Loading

    private func script(at path: String) async throws -> Loaded {
        if self.path != path || loading == nil {
            self.path = path
            loading = Task { [transport, folder] in
                let source = try await Self.source(at: path, over: transport, folder: folder)
                return try Self.load(source)
            }
        }
        do {
            guard let loading else { throw Self.unreadable }
            return try await loading.value
        } catch {
            if self.path == path { loading = nil }
            throw error
        }
    }

    private static func source(at path: String, over transport: HTTPTransport, folder: URL) async throws -> Data {
        guard path.wholeMatch(of: /\/s\/player\/[A-Za-z0-9_-]+\/[A-Za-z0-9_.\/-]+\.js/) != nil, !path.contains(".."),
              let url = URL(string: "https://www.youtube.com" + path) else { throw unreadable }
        let file = folder.appending(path: path.replacing("/", with: "_"))
        if let saved = try? Data(contentsOf: file) { return saved }
        let (data, response) = try await transport.data(URLRequest(url: url, timeoutInterval: 20))
        guard response.statusCode == 200, data.count > 100_000 else { throw LastWaveError.http(status: response.statusCode) }
        // Only the current one is of any use.
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }

    private static func load(_ source: Data) throws -> Loaded {
        guard let names = functions(in: source), let timestamp = timestamp(in: source),
              let end = source.range(of: Data("})(_yt_player);".utf8), options: .backwards)?.lowerBound,
              let browser = Bundle.main.url(forResource: "browser", withExtension: "js"), let context = JSContext(virtualMachine: JSVirtualMachine())
        else { throw unreadable }
        context.evaluateScript(try String(contentsOf: browser, encoding: .utf8))
        // The functions are only in reach from inside the script's own braces.
        let hook = """
        ;g.lastwave={signature:function(INPUT){return \(names.signature)},pace:function(n){return new g.\(names.address)\
        ("https://a.googlevideo.com/videoplayback?n="+n,!0).get("n")}};
        """
        context.evaluateScript(String(decoding: source[..<end] + Data(hook.utf8) + source[end...], as: UTF8.self))
        // An error further on in the script does not matter once the functions are there.
        guard let functions = context.objectForKeyedSubscript("_yt_player")?.objectForKeyedSubscript("lastwave"), functions.isObject else { throw unreadable }
        return Loaded(functions: functions, timestamp: timestamp)
    }

    private static func timestamp(in source: Data) -> Int? {
        guard let name = source.range(of: Data("signatureTimestamp".utf8)) else { return nil }
        return Int(String(decoding: source[name.upperBound...].dropFirst().prefix { (48...57).contains($0) }, as: UTF8.self))
    }

    /// Finds the call that opens a signature and the class that reads addresses, next to where the script asks for
    /// another media address with `alr=yes`. The landmarks are QuackJS's (GPL-3.0, see UPSTREAM_NOTICES.md).
    static func functions(in source: Data) -> (signature: String, address: String)? {
        let mark = Data(#".set("alr","yes")"#.utf8)
        var found: (signature: String, address: String)?
        var offset = source.startIndex
        while let place = source.range(of: mark, in: offset..<source.endIndex) {
            offset = place.upperBound
            let before = String(decoding: source[max(source.startIndex, place.lowerBound - 160)..<place.lowerBound], as: UTF8.self)
            let after = String(decoding: source[place.lowerBound..<min(source.endIndex, place.lowerBound + 260)], as: UTF8.self)
            guard let holder = before.firstMatch(of: /[A-Za-z0-9_$]+$/)?.output,
                  let maker = before.matches(of: /([A-Za-z0-9_$]+)\s*=\s*new\s+g\.([A-Za-z0-9_$]+)\s*\([^,()]+,\s*!0\s*\)/).last(where: { $0.1 == holder }),
                  let call = after.firstMatch(of: /([A-Za-z0-9_$]+)\((\d+),(\d+),\s*[A-Za-z0-9_$]+\(\d+,\d+,/) else { continue }
            let pair = ("\(call.1)(\(call.2),\(call.3),INPUT)", String(maker.2))
            // Two different answers mean that this is not understood.
            if let found, found != pair { return nil }
            found = pair
        }
        return found
    }
}
