import AVFoundation

/// A resolved song, ready to hand to the player.
@MainActor
struct PreparedSong {
    let entryID: QueueEntry.ID
    let trackID: Track.ID
    let stream: AudioStream
    /// True when it was resolved past every cache, so another try would change nothing.
    let isFresh: Bool
    let item: AVPlayerItem
    let equalizer: EqualizerControl
    /// The asset only keeps a weak reference to its loader.
    private let loader: MediaLoader?
    var media: StreamedMedia? { loader?.media }

    init(_ entry: QueueEntry, stream: AudioStream, isFresh: Bool) async {
        entryID = entry.id
        trackID = entry.track.id
        self.stream = stream
        self.isFresh = isFresh
        equalizer = EqualizerControl()
        let (asset, loader) = Self.asset(for: stream.source)
        self.loader = loader
        item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        // The system renders HLS and Atmos itself; neither lets an app at the samples.
        if case .hls = stream.source { return }
        guard !stream.quality.isAtmos, stream.quality.codec != .eac3 else { return }
        // A failure here also fails the item, which is where the engine handles it.
        if let track = try? await asset.loadTracks(withMediaType: .audio).first { item.audioMix = equalizer.audioMix(for: track) }
    }

    static func asset(for source: StreamSource) -> (AVURLAsset, MediaLoader?) {
        switch source {
        case .file(let url):
            return (AVURLAsset(url: url), nil)
        case .hls(let url, let headers):
            return (AVURLAsset(url: url, options: headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]), nil)
        case .remote(let url, let headers):
            return loaded(StreamedMedia(url, headers: headers))
        case .hybrid(let plan):
            return loaded(StreamedMedia(plan))
        case .dash(let plan):
            return loaded(StreamedMedia(plan))
        case .sabr(let plan):
            return loaded(StreamedMedia(plan))
        }
    }

    static func loaded(_ media: StreamedMedia) -> (AVURLAsset, MediaLoader?) {
        let loader = MediaLoader(media)
        // Any scheme AVFoundation does not know makes it ask the loader.
        var address = URLComponents()
        address.scheme = "lastwave-media"
        address.host = UUID().uuidString
        let asset = AVURLAsset(url: address.url ?? URL(filePath: "/"))
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "in.clashprojects.lastwave.media"))
        return (asset, loader)
    }
}
