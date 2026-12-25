import AVFoundation

/// Sound as it comes in, mono.
struct Recording: Sendable {
    var rate: Double
    var chunks: AsyncStream<[Float]>
    var stop: @Sendable () async -> Void = {}
}

@MainActor
final class Microphone {
    private let engine = AVAudioEngine()
    private var chunks: AsyncStream<[Float]>.Continuation?

    static func listen() async throws -> Recording {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw LastWaveError.invalidInput("LastWave can't hear anything. Allow the microphone in the Settings app.")
        }
        let microphone = Microphone()
        do {
            return try microphone.start()
        } catch {
            microphone.stop()
            throw error
        }
    }

    private func start() throws -> Recording {
        let session = AVAudioSession.sharedInstance()
        // Another app's music goes on, so that it can be recognized as well.
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw LastWaveError.unplayable("There is no microphone.") }
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        chunks = continuation
        // Called on an audio thread, so it must not inherit this type's isolation.
        input.installTap(onBus: 0, bufferSize: 4_096, format: format) { @Sendable buffer, _ in
            guard let channels = buffer.floatChannelData else { return }
            continuation.yield(Array(UnsafeBufferPointer(start: channels[0], count: Int(buffer.frameLength))))
        }
        engine.prepare()
        try engine.start()
        return Recording(rate: format.sampleRate, chunks: stream) { await self.stop() }
    }

    private func stop() {
        if chunks != nil { engine.inputNode.removeTap(onBus: 0) }
        chunks?.finish()
        chunks = nil
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
