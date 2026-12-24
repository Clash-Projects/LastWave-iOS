import AVFoundation
import Synchronization

/// Answers AVFoundation's byte requests for media that only exists in pieces on a server.
final class MediaLoader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    private let media: StreamedMedia
    private let running = Mutex<[ObjectIdentifier: Task<Void, Never>]>([:])

    init(_ media: StreamedMedia) { self.media = media }

    deinit { running.withLock { $0.values.forEach { $0.cancel() } } }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        let id = ObjectIdentifier(loadingRequest)
        running.withLock { running in
            running[id] = Task { [weak self, media] in
                await Self.answer(loadingRequest, from: media)
                guard let self else { return }
                self.running.withLock { $0[id] = nil }
            }
        }
        return true
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        print("✔ LOADER cancel", ContinuousClock.now, loadingRequest.dataRequest?.requestedOffset ?? -1, loadingRequest.dataRequest?.currentOffset ?? -1)
        running.withLock { $0.removeValue(forKey: ObjectIdentifier(loadingRequest)) }?.cancel()
    }

    private static func answer(_ request: AVAssetResourceLoadingRequest, from media: StreamedMedia) async {
        do {
            let layout = try await media.layout()
            // AVFoundation first asks for two bytes, only to learn the type and length and that ranges work.
            if let information = request.contentInformationRequest {
                information.contentType = layout.contentType
                information.contentLength = layout.length
                information.isByteRangeAccessSupported = true
            }
            if let wanted = request.dataRequest {
                var position = wanted.requestedOffset
                print("✔ LOADER", ContinuousClock.now, layout.length, wanted.requestedOffset, wanted.requestedLength, wanted.requestsAllDataToEndOfResource)
                let end = wanted.requestsAllDataToEndOfResource ? layout.length : min(layout.length, position + Int64(wanted.requestedLength))
                while position < end {
                    let data = try await media.data(at: position)
                    guard !Task.isCancelled else { return }
                    let part = data.prefix(Int(min(Int64(data.count), end - position)))
                    wanted.respond(with: part)
                    position += Int64(part.count)
                }
            }
            guard !Task.isCancelled else { return }
            request.finishLoading()
        } catch {
            guard !Task.isCancelled else { return }
            request.finishLoading(with: error)
        }
    }
}
