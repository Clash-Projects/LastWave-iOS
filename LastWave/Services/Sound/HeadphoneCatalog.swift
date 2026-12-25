import Foundation

/// The AutoEq project's public collection of headphone measurements.
actor HeadphoneCatalog: HeadphoneProviding {
    private static let address = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results"
    private static let shelfLife: TimeInterval = 30 * 24 * 3600

    private let fetch: ServiceFetch
    private let file: URL
    private var models: [HeadphoneModel] = []

    init(
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 20, totalTimeout: 60),
        file: URL = .cachesDirectory.appending(path: "Headphones.md")
    ) {
        self.fetch = fetch
        self.file = file
    }

    func models(matching query: String) async throws -> [HeadphoneModel] {
        let words = query.lowercased().split(separator: " ")
        guard let first = words.first else { return [] }
        let found = try await all().filter { model in
            let text = "\(model.name) \(model.source)".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        func rank(_ model: HeadphoneModel) -> (Int, Int, String) {
            (model.name.lowercased().hasPrefix(first) ? 0 : 1, model.name.count, model.name)
        }
        return Array(found.sorted { rank($0) < rank($1) }.prefix(60))
    }

    func profile(of model: HeadphoneModel) async throws -> HeadphoneProfile {
        let folder = model.path.split(separator: "/").last.map(String.init) ?? ""
        let text = String(decoding: try await load("\(model.path)/\(folder)%20ParametricEQ.txt"), as: UTF8.self)
        guard let profile = Self.profile(of: model, from: text) else { throw LastWaveError.badResponse("This profile can't be read.") }
        return profile
    }

    private func all() async throws -> [HeadphoneModel] {
        if !models.isEmpty { return models }
        let saved = try? Data(contentsOf: file)
        let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let saved, let date, date.timeIntervalSinceNow > -Self.shelfLife {
            models = Self.models(in: String(decoding: saved, as: UTF8.self))
            if !models.isEmpty { return models }
        }
        do {
            let data = try await load("INDEX.md")
            let new = Self.models(in: String(decoding: data, as: UTF8.self))
            guard !new.isEmpty else { throw LastWaveError.badResponse("The list of headphones can't be read.") }
            try? data.write(to: file)
            models = new
        } catch {
            // An old list is better than none.
            guard let saved else { throw error }
            models = Self.models(in: String(decoding: saved, as: UTF8.self))
        }
        return models
    }

    private func load(_ path: String) async throws -> Data {
        guard let url = URL(string: "\(Self.address)/\(path)") else { throw LastWaveError.notFound("There is no profile for these headphones.") }
        let (data, response) = try await fetch(URLRequest(url: url))
        guard response.statusCode == 200 else { throw LastWaveError.http(status: response.statusCode) }
        return data
    }

    /// Lines like `- [Name](./folder/Name) by Somebody on Some Rig`.
    static func models(in index: String) -> [HeadphoneModel] {
        index.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("- ["), let link = line.range(of: "](./"),
                  let credit = line.range(of: ") by ", options: .backwards), link.upperBound <= credit.lowerBound else { return nil }
            return HeadphoneModel(
                name: String(line[..<link.lowerBound].dropFirst(3)),
                source: line[credit.upperBound...].replacing(" on ", with: " · ").trimmingCharacters(in: .whitespaces),
                path: String(line[link.upperBound..<credit.lowerBound])
            )
        }
    }

    /// "Preamp: -6.3 dB", then lines like "Filter 1: ON LSC Fc 105 Hz Gain 6.5 dB Q 0.70".
    static func profile(of model: HeadphoneModel, from text: String) -> HeadphoneProfile? {
        var profile = HeadphoneProfile(model: model, preamp: 0, filters: [])
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ")
            func number(after word: String) -> Double? {
                guard let index = words.firstIndex(where: { $0 == word }), index + 1 < words.count, let value = Double(words[index + 1]), value.isFinite
                else { return nil }
                return value
            }
            if let preamp = number(after: "Preamp:") { profile.preamp = preamp }
            guard words.first == "Filter", words.contains("ON") else { continue }
            let shapes: [Substring: SoundFilter.Shape] = ["PK": .peak, "LSC": .lowShelf, "HSC": .highShelf]
            guard let shape = words.lazy.compactMap({ shapes[$0] }).first, let frequency = number(after: "Fc"),
                  let gain = number(after: "Gain"), let quality = number(after: "Q") else { return nil }
            profile.filters.append(SoundFilter(shape: shape, frequency: frequency, gain: gain, quality: quality))
        }
        return (1...HeadphoneProfile.largest).contains(profile.filters.count) ? profile : nil
    }
}
