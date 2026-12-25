import Foundation

struct SongRecognizer: SongRecognizing {
    /// Seconds of sound after which the service is asked: most songs are known early, and noisy ones need more.
    private static let attempts: [Double] = [4, 8, 12]
    private static let silence: Float = 0.001

    var fetch: ServiceFetch = ServiceHTTP.live(idleTimeout: 10, totalTimeout: 15)
    var listen: @Sendable () async throws -> Recording = { try await Microphone.listen() }

    func recognize() async throws -> RecognizedSong {
        let recording = try await listen()
        defer { Task { await recording.stop() } }
        var heard: [Float] = []
        var attempts = Self.attempts[...]
        for await chunk in recording.chunks {
            heard += chunk
            guard let seconds = attempts.first, Double(heard.count) >= seconds * recording.rate else { continue }
            attempts.removeFirst()
            if heard.contains(where: { abs($0) > Self.silence }), let song = try await identify(heard, rate: recording.rate) { return song }
            if attempts.isEmpty { break }
        }
        try Task.checkCancellation()
        throw LastWaveError.notFound(
            heard.contains { abs($0) > Self.silence } ? "No song found. Try again closer to the music." : "It's too quiet here to hear a song."
        )
    }

    private func identify(_ samples: [Float], rate: Double) async throws -> RecognizedSong? {
        guard let fingerprint = AudioFingerprint(Self.resampled(samples, from: rate)) else { return nil }
        let (data, response) = try await fetch(try Self.request(for: fingerprint, at: .now))
        switch response.statusCode {
        case 200..<300: return Self.song(in: JSONNode(data))
        // Nothing found, or asked too often: the next attempt has more to go on.
        case 404, 429: return nil
        case let status: throw LastWaveError.http(status: status)
        }
    }

    static func song(in answer: JSONNode) -> RecognizedSong? {
        let track = answer["track"]
        guard let title = track["title"].string, !title.isEmpty else { return nil }
        let details = track["sections"].array.first { $0["type"].string == "SONG" }?["metadata"].array
        return RecognizedSong(
            title: title, artist: track["subtitle"].string ?? "", album: details?.first { $0["title"].string == "Album" }?["text"].string,
            artworkURL: (track["images", "coverarthq"].string ?? track["images", "coverart"].string).flatMap(URL.init(string:))
        )
    }

    private static func request(for fingerprint: AudioFingerprint, at date: Date) throws -> URLRequest {
        let path = "https://amp.shazam.com/discovery/v5/en/US/android/-/tag/\(UUID().uuidString)/\(UUID().uuidString.lowercased())"
        guard let url = URL(string: path + "?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true&video=v3") else {
            throw URLError(.badURL)
        }
        let timestamp = Int(date.timeIntervalSince1970)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("en_US", forHTTPHeaderField: "Content-Language")
        // The service only answers what looks like its Android app.
        request.setValue("Dalvik/2.1.0 (Linux; U; Android 6.0.1; SM-G920F Build/MMB29K)", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            // It wants a place, but not to know the real one.
            "geolocation": ["altitude": 300, "latitude": 45, "longitude": 2],
            "signature": ["samplems": fingerprint.milliseconds, "timestamp": timestamp, "uri": fingerprint.address],
            "timestamp": timestamp, "timezone": "Europe/Paris",
        ] as [String: Any])
        return request
    }

    /// Windowed sinc, which keeps what is above the new range from folding back into it.
    static func resampled(_ samples: [Float], from rate: Double) -> [Float] {
        let step = rate / Double(AudioFingerprint.sampleRate)
        guard step != 1 else { return samples }
        let width = max(step, 1), reach = 8 * width
        return (0..<Int(Double(samples.count) / step)).map { index in
            let center = Double(index) * step
            var sum = 0.0, weights = 0.0
            for place in max(0, Int((center - reach).rounded(.up)))...min(samples.count - 1, Int(center + reach)) {
                let distance = Double(place) - center
                let x = Double.pi * distance / width
                let weight = (x == 0 ? 1 : sin(x) / x) * (0.5 + 0.5 * cos(.pi * distance / reach))
                sum += Double(samples[place]) * weight
                weights += weight
            }
            return Float(sum / weights)
        }
    }
}
