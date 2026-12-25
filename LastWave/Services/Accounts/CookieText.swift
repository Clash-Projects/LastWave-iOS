import Foundation

/// Cookies as people paste them: a header line, a cookies.txt file, or the JSON of a browser extension.
enum CookieText {
    static func parse(_ text: String) -> [String: String] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("[") || text.hasPrefix("{") { return json(JSONNode(Data(text.utf8))) }
        var cookies: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            var line = line.trimmingCharacters(in: .whitespaces)
            // In cookies.txt this mark is part of the data, unlike other lines that start with "#".
            if line.lowercased().hasPrefix("#httponly_") { line.removeFirst(10) } else if line.hasPrefix("#") { continue }
            let columns = line.components(separatedBy: "\t")
            if columns.count >= 7 {
                add(columns[5], columns[6], to: &cookies)
                continue
            }
            if line.lowercased().hasPrefix("cookie:") { line.removeFirst(7) }
            for pair in line.split(whereSeparator: { $0 == ";" || $0 == "\t" }) {
                guard let equals = pair.firstIndex(of: "=") else { continue }
                add(String(pair[..<equals]), String(pair[pair.index(after: equals)...]), to: &cookies)
            }
        }
        return cookies
    }

    static func header(_ cookies: [String: String]) -> String {
        cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    private static func json(_ root: JSONNode) -> [String: String] {
        var cookies: [String: String] = [:]
        let list = root.array.isEmpty ? root["cookies"].array : root.array
        for entry in list {
            if let name = entry["name"].string, let value = entry["value"].string { add(name, value, to: &cookies) }
        }
        if list.isEmpty { for (name, value) in root.strings { add(name, value, to: &cookies) } }
        return cookies
    }

    private static func add(_ name: String, _ value: String, to cookies: inout [String: String]) {
        let name = name.trimmingCharacters(in: .whitespaces)
        var value = value.trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.first == "\"", value.last == "\"" { value = String(value.dropFirst().dropLast()) }
        // Anything else would let a paste add headers of its own.
        let isSafe = (name + value).unicodeScalars.allSatisfy { $0.isASCII && $0.value > 32 && $0.value != 127 && $0 != ";" }
        if !name.isEmpty, !value.isEmpty, isSafe { cookies[name] = value }
    }
}
