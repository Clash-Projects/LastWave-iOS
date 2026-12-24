import Foundation

/// Addon answers come in many spellings and types, so they are read field by field from this.
enum AddonJSON: Decodable, Hashable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case decimal(Double)
    case string(String)
    case array([AddonJSON])
    case object([String: AddonJSON])

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let string = try? value.decode(String.self) {
            self = .string(string)
        } else if let bool = try? value.decode(Bool.self) {
            self = .bool(bool)
        } else if let integer = try? value.decode(Int64.self) {
            self = .integer(integer)
        } else if let decimal = try? value.decode(Double.self) {
            self = .decimal(decimal)
        } else if let array = try? value.decode([AddonJSON].self) {
            self = .array(array)
        } else {
            self = .object(try value.decode([String: AddonJSON].self))
        }
    }

    /// Nil for a missing field and for `null`.
    subscript(key: String) -> AddonJSON? {
        guard case .object(let fields) = self, let value = fields[key], value != .null else { return nil }
        return value
    }

    /// A scalar as text, trimmed; nil when empty.
    var text: String? {
        let text = switch self {
        case .string(let value): value.trimmingCharacters(in: .whitespacesAndNewlines)
        case .integer(let value): String(value)
        case .decimal(let value): String(value)
        case .bool(let value): String(value)
        case .null, .array, .object: ""
        }
        return text.isEmpty ? nil : text
    }

    /// A number, also when it was sent as text.
    var number: Double? {
        let number: Double? = switch self {
        case .integer(let value): Double(value)
        case .decimal(let value): value
        case .string: text.flatMap(Double.init)
        case .null, .bool, .array, .object: nil
        }
        return number.flatMap { $0.isFinite ? $0 : nil }
    }

    var isTrue: Bool { self == .bool(true) || text?.lowercased() == "true" }

    var list: [AddonJSON]? {
        if case .array(let items) = self { items } else { nil }
    }

    var isContainer: Bool {
        switch self {
        case .array, .object: true
        case .null, .bool, .integer, .decimal, .string: false
        }
    }
}

// MARK: - Quality

extension AddonJSON {
    private static let mediaKeys = ["metadata", "meta", "mediaMetadata", "media_metadata", "audio"]
    private static let nestedKeys = [
        "streamInfo", "stream_info", "streamMetadata", "stream_metadata", "audioInfo", "audio_info", "info", "stream", "track", "data",
    ]
    private static let qualityWordKeys = ["audioQuality", "audio_quality", "quality", "format", "codec", "audioMode", "audio_mode", "description"]
    private static let depthAndRateKeys = ["bit_depth_rate", "bitDepthRate"]
    private static let depthKeys = [
        "bitDepth", "bit_depth", "bitdepth", "bitType", "bit_type", "bitsPerSample", "bits_per_sample", "depth", "bits",
    ] + depthAndRateKeys
    private static let rateKeys = [
        "clockRate", "clock_rate", "sampleRate", "sample_rate", "samplerate", "samplingRate", "sampling_rate",
        "audioSamplingRate", "audio_sampling_rate", "rate", "clock",
    ]

    /// Bits per sample, wherever the answer hides it.
    var bitDepth: Int? {
        switch self {
        case .integer, .decimal: return number.flatMap { (8...32).contains($0) ? Int($0) : nil }
        case .string(let text): return Self.bitDepth(inWords: text)
        case .array(let items): return items.lazy.compactMap(\.bitDepth).first
        case .null, .bool: return nil
        case .object(let fields):
            if let depth = first(of: Self.mediaKeys, { $0.isContainer ? $0.bitDepth : nil }) { return depth }
            if let depth = first(of: Self.depthKeys, { $0.bitDepth }) { return depth }
            if let depth = first(of: Self.nestedKeys, { $0.isContainer ? $0.bitDepth : nil }) { return depth }
            if let depth = first(of: Self.qualityWordKeys, { $0.text.flatMap(Self.bitDepth(inWords:)) }) { return depth }
            let similar = fields.keys.sorted().filter { name in
                let key = name.lowercased()
                return key == "type" || (key.contains("bit") && !key.contains("rate"))
            }
            return first(of: similar, { $0.bitDepth })
        }
    }

    /// In Hz.
    var sampleRate: Double? {
        switch self {
        case .integer, .decimal: return number.flatMap(Self.hertz)
        case .string(let text): return number.flatMap(Self.hertz) ?? Self.sampleRate(inWords: text)
        case .array(let items): return items.lazy.compactMap(\.sampleRate).first
        case .null, .bool: return nil
        case .object:
            if let rate = first(of: Self.mediaKeys, { $0.isContainer ? $0.sampleRate : nil }) { return rate }
            if let rate = first(of: Self.rateKeys, { $0.sampleRate }) { return rate }
            if let rate = first(of: Self.nestedKeys, { $0.isContainer ? $0.sampleRate : nil }) { return rate }
            return first(of: Self.qualityWordKeys + Self.depthAndRateKeys, { $0.text.flatMap(Self.sampleRate(inWords:)) })
        }
    }

    var isAtmos: Bool {
        if self["atmos"]?.isTrue == true { return true }
        let words = (Self.qualityWordKeys + ["streamQuality"]).compactMap { self[$0]?.text }
            + (self["audioModes"]?.list ?? []).compactMap(\.text)
        return Self.atmosWords.isFound(in: words.joined(separator: " "))
    }

    private func first<Value>(of keys: [String], _ read: (AddonJSON) -> Value?) -> Value? {
        for key in keys {
            if let value = self[key].flatMap(read) { return value }
        }
        return nil
    }

    private static let atmosWords = TextPattern(#"atmos|dolby|eac3|ec-?3"#, ignoringCase: true)
    private static let depthWord = TextPattern(#"(?:^|\D)(16|24|32)(?:[\s_-]?bit|\s*/)"#, ignoringCase: true)
    private static let hiResWord = TextPattern(#"hi[\s_-]?res|ultra[\s_-]?hd"#, ignoringCase: true)
    private static let cdWord = TextPattern("lossless|cd|hd", ignoringCase: true)
    private static let slashRate = TextPattern(#"(?:16|24|32)[\s_-]*(?:bit)?\s*/\s*(\d{2,6}(?:\.\d+)?)"#, ignoringCase: true)
    private static let kiloRate = TextPattern(#"\b(44\.1|48|88\.2|96|176\.4|192|352\.8|384)\s*k(?:hz)?\b"#, ignoringCase: true)
    private static let hertzRate = TextPattern(#"\b(44100|48000|88200|96000|176400|192000|352800|384000)\b"#)

    static func bitDepth(inWords words: String) -> Int? {
        if let match = depthWord.firstMatch(in: words) { return Int(match[1]) }
        if hiResWord.isFound(in: words) { return 24 }
        if cdWord.isFound(in: words) { return 16 }
        return Int(words.trimmingCharacters(in: .whitespaces)).flatMap { (8...32).contains($0) ? $0 : nil }
    }

    static func sampleRate(inWords words: String) -> Double? {
        let match = slashRate.firstMatch(in: words) ?? kiloRate.firstMatch(in: words) ?? hertzRate.firstMatch(in: words)
        return match.flatMap { Double($0[1]) }.flatMap(hertz)
    }

    /// Accepts Hz and kHz; anything that is no audio rate is dropped.
    private static func hertz(_ value: Double) -> Double? {
        let rate = value < 1_000 ? value * 1_000 : value
        return (8_000...768_000).contains(rate) ? rate : nil
    }
}
