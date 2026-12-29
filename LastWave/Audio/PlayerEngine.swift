import AVFoundation
import Network
import Observation

@MainActor
@Observable
final class PlayerEngine: PlayerControlling {
    private(set) var state: PlaybackState = .idle { didSet { if staysAwake { keepAwake() } } }
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var rate: Float = 1
    private(set) var sleepTimer: SleepTimer?
    private(set) var lastMix: MixStatus?
    private(set) var qualitySource: QualitySource = .automatic
    private(set) var isSwitchingQuality = false
    private(set) var qualityMessage: String?
    private(set) var smartArrangeNote: String?
    var allowsAutoplay = true
    var staysAwake = false { didSet { keepAwake() } }
    private var list = PlayQueue() { didSet { saveQueue() } }
    private var song: PreparedSong?

    var queue: [QueueEntry] { list.entries }
    var currentIndex: Int? { list.index }
    var isShuffled: Bool { list.isShuffled }
    var repeatMode: RepeatMode { list.repeatMode }
    var streamQuality: StreamQuality? { song?.stream.quality }
    var streamProvider: String? { song?.stream.provider }

    @ObservationIgnored private let resolver: any StreamResolving
    /// Asked when a song was found, but its file doesn't play.
    @ObservationIgnored private let backup: (any StreamResolving)?
    @ObservationIgnored private var usesBackup = false
    /// Addons only, for a manual lossless upgrade of the current song.
    @ObservationIgnored private let addonResolver: (any StreamResolving)?
    /// The queue entry a quality override belongs to; the next song is automatic again.
    @ObservationIgnored private var qualityOverrideEntry: QueueEntry.ID?
    @ObservationIgnored private var switchTask: Task<Void, Never>?
    @ObservationIgnored private let catalog: any MusicCatalog
    @ObservationIgnored private let library: any LibraryStoring
    @ObservationIgnored private let downloads: any DownloadManaging
    @ObservationIgnored private let playCache: PlayCache?
    @ObservationIgnored private var cacheTask: Task<Void, Never>?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let store: PlaybackStore
    @ObservationIgnored private let listener: SongListener
    @ObservationIgnored private let podcasts: (any PodcastStoring)?
    @ObservationIgnored private let covers: CoverStore?
    /// Entries whose cover was looked for.
    @ObservationIgnored private var coverSearches: Set<QueueEntry.ID> = []
    /// Tempo/key/energy heard per song, for Smart Arrange.
    @ObservationIgnored private var facts: [Track.ID: TrackFacts] = [:]
    /// Loudness correction in dB measured from the audio itself, per song,
    /// for streams that carry none (addons, downloads, cache).
    @ObservationIgnored private var measuredGain: [Track.ID: Double] = [:]
    @ObservationIgnored private var measuringGain: Set<Track.ID> = []
    @ObservationIgnored private var arrangeTask: Task<Void, Never>?
    @ObservationIgnored private var arrangeSignature = "" 

    @ObservationIgnored private var player = AVQueuePlayer()
    @ObservationIgnored private var playerObservers: [NSKeyValueObservation] = []
    @ObservationIgnored private var ticker: Any?
    @ObservationIgnored private var itemObserver: NSKeyValueObservation?
    @ObservationIgnored private var system: SystemControls?
    /// Output route the saved headphone profile was last applied for.
    @ObservationIgnored private var profiledRoute: String?
    @ObservationIgnored private let network = NWPathMonitor()

    /// What the user asked for, whatever the player is doing right now.
    @ObservationIgnored private var wantsPlay = false
    @ObservationIgnored private var isInBackground = false
    @ObservationIgnored private var resumesAfterInterruption = false
    /// The song after the current one, already in the player's own queue or on `deck`.
    @ObservationIgnored private var upcoming: PreparedSong?
    /// Second player that holds `upcoming` when the two songs are to be mixed.
    @ObservationIgnored private var deck: AVQueuePlayer?
    @ObservationIgnored private var mix: RunningMix?
    /// How `upcoming` comes in, the work on that, and the settings it was made for.
    @ObservationIgnored private var plan: MixPlan?
    @ObservationIgnored private var planning: Task<Void, Never>?
    @ObservationIgnored private var plannedStyle: MixStyle?
    /// Where `deck` waits.
    @ObservationIgnored private var cue: TimeInterval = 0
    /// Entry whose preload failed: resolve it past the caches when its turn comes.
    @ObservationIgnored private var suspect: QueueEntry.ID?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var preload: (id: QueueEntry.ID, task: Task<Void, Never>)?
    @ObservationIgnored private var radio: Task<Void, Never>?
    /// Last song radio had nothing new for.
    @ObservationIgnored private var exhaustedSeed: Track.ID?
    /// Songs heard since launch, for Don't Repeat Current Session.
    @ObservationIgnored private var sessionPlayed: Set<String> = []
    @ObservationIgnored private var continuesWithRadio = false
    @ObservationIgnored private var sleep: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    /// Position at which the current song was last resolved past the caches.
    @ObservationIgnored private var retriedAt: TimeInterval = 0

    /// Target of a seek that has not landed; `player.currentTime()` is stale until it does.
    @ObservationIgnored private var pendingSeek: TimeInterval?
    @ObservationIgnored private var seekID = 0
    /// A seek before the item is ready would raise an exception.
    @ObservationIgnored private var seeksWhenReady = false

    @ObservationIgnored private var progress = PlayProgress()
    @ObservationIgnored private var lastTick = ContinuousClock.now
    @ObservationIgnored weak var observer: (any PlayObserving)?
    @ObservationIgnored private var lastSavedPosition: TimeInterval = 0

    init(
        resolver: any StreamResolving, backup: (any StreamResolving)? = nil, addon: (any StreamResolving)? = nil,
        catalog: any MusicCatalog, library: any LibraryStoring, downloads: any DownloadManaging, settings: AppSettings, playCache: PlayCache? = nil,
        lyrics: (any LyricsProviding)? = nil, podcasts: (any PodcastStoring)? = nil, covers: CoverStore? = nil,
        folder: URL = .applicationSupportDirectory.appending(path: "Player")
    ) {
        self.resolver = resolver
        self.backup = backup
        self.addonResolver = addon
        self.catalog = catalog
        self.library = library
        self.downloads = downloads
        self.playCache = playCache
        self.settings = settings
        store = PlaybackStore(folder: folder)
        listener = SongListener(lyrics: lyrics)
        self.podcasts = podcasts
        self.covers = covers
        network.start(queue: DispatchQueue(label: "in.clashprojects.lastwave.network"))
        system = SystemControls { [weak self] in self?.perform($0) } onEvent: { [weak self] in self?.handle($0) }

        if let saved = store.load() {
            list = saved.queue
            position = saved.position
            duration = list.current?.track.duration ?? 0
            state = list.current == nil ? .idle : .paused
        }
        rate = Float(min(max(settings.tempo, 0.5), 2))
        connect(AVQueuePlayer())
        watch()
        publish()
    }

    // MARK: Transport

    func livePosition(at date: Date) -> TimeInterval {
        guard state == .playing, pendingSeek == nil else { return position }
        let now = player.currentTime().seconds + date.timeIntervalSinceNow * Double(rate)
        guard now.isFinite else { return position }
        return duration > 0 ? min(max(0, now), duration) : max(0, now)
    }

    func play(_ tracks: [Track], startingAt index: Int) {
        guard !tracks.isEmpty else { return }
        list.replace(with: tracks, startingAt: index)
        failures = 0
        startCurrent()
    }

    func resume() {
        guard list.current != nil, !(wantsPlay && (state == .playing || state == .loading)) else { return }
        wantsPlay = true
        failures = 0
        if let song, song.stream.expiresAt.map({ $0 < .now }) ?? false, song.item.status != .failed {
            load(fresh: true)
        } else if song != nil {
            startPlayer()
            sync()
        } else {
            load()
        }
    }

    func pause() {
        wantsPlay = false
        resumesAfterInterruption = false
        continuesWithRadio = false
        guard list.current != nil else { return }
        if song == nil { loadTask?.cancel() }
        finishMix()
        player.pause()
        if pendingSeek == nil, song != nil { position = currentTime ?? position }
        state = .paused
        savePosition()
        publish()
    }

    func next() {
        guard let index = list.following else { return }
        failures = 0
        move(to: index)
    }

    func previous() {
        guard list.current != nil else { return }
        if position <= 3, let index = list.preceding {
            failures = 0
            move(to: index)
        } else {
            seek(to: 0)
        }
    }

    func jump(to entryID: QueueEntry.ID) {
        guard let index = list.entries.firstIndex(where: { $0.id == entryID }) else { return }
        failures = 0
        move(to: index)
    }

    func seek(to target: TimeInterval) {
        guard list.current != nil, target.isFinite else { return }
        finishMix()
        position = duration > 0 ? min(max(0, target), duration) : max(0, target)
        lastSavedPosition = position
        if song != nil {
            if song?.item.status == .readyToPlay, player.status == .readyToPlay {
                performSeek()
            } else {
                pendingSeek = position
                seeksWhenReady = true
            }
        }
        savePosition()
        publish()
    }

    // MARK: Queue edits

    func playNext(_ tracks: [Track]) { add(tracks) { $0.playNext(tracks) } }
    func append(_ tracks: [Track]) { add(tracks) { $0.append(tracks) } }

    private func add(_ tracks: [Track], _ change: (inout PlayQueue) -> Void) {
        guard !tracks.isEmpty else { return }
        let wasEmpty = list.current == nil
        change(&list)
        wasEmpty ? startCurrent() : prepareNext()
    }

    func removeFromQueue(_ entryID: QueueEntry.ID) {
        let isCurrent = list.current?.id == entryID
        let hasFollowing = list.following != nil && list.entries.count > 1
        list.remove(entryID)
        guard isCurrent else { return prepareNext() }
        if list.current == nil {
            stop()
        } else if hasFollowing, wantsPlay {
            startCurrent()
        } else {
            rest()
        }
    }

    func moveQueue(fromOffsets source: IndexSet, toOffset destination: Int) {
        list.move(fromOffsets: source, toOffset: destination)
        prepareNext()
    }

    func setShuffled(_ on: Bool) {
        list.setShuffled(on)
        prepareNext()
    }

    func setRepeatMode(_ mode: RepeatMode) {
        list.repeatMode = mode
        prepareNext()
    }

    func setRate(_ rate: Float) {
        guard rate.isFinite else { return }
        self.rate = min(max(0.5, rate), 2)
        settings.tempo = Double(self.rate)
        finishMix()
        // Beats are only matched at normal speed.
        forgetPlan()
        player.defaultRate = self.rate
        if player.rate != 0 { player.rate = self.rate }
        publish()
    }

    func setSleepTimer(_ timer: SleepTimer?) {
        sleep?.cancel()
        sleepTimer = timer
        if case .at(let date) = timer {
            sleep = Task {
                try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                sleepTimer = nil
                pause()
            }
        }
        // Stopping after this song means nothing may be queued behind it.
        prepareNext()
    }

    // MARK: Quality upgrade / restore

    func upgradeToLossless() { switchQuality(to: .addonLossless) }
    func restoreYouTubeQuality() { switchQuality(to: .youTube) }
    func clearQualityMessage() { qualityMessage = nil }

    /// Re-resolves the current song from the chosen source while the current
    /// stream keeps playing, then swaps at the same position. The queue is
    /// untouched; a failure leaves playback exactly as it was and reports
    /// through `qualityMessage` instead of interrupting the song.
    private func switchQuality(to source: QualitySource) {
        guard let entry = list.current, entry.track.podcast == nil, !isSwitchingQuality else { return }
        if source == .addonLossless, addonResolver == nil {
            qualityMessage = "No addon is available to upgrade this song."
            return
        }
        if source == .youTube, backup == nil {
            qualityMessage = "YouTube is not available for this song."
            return
        }
        isSwitchingQuality = true
        qualityMessage = nil
        switchTask?.cancel()
        switchTask = Task {
            defer { isSwitchingQuality = false }
            do {
                let prepared = try await prepare(entry, fresh: true, source: source)
                guard !Task.isCancelled, list.current?.id == entry.id else { return }
                if source == .addonLossless, !prepared.stream.quality.isLossless {
                    qualityMessage = "Your addons could not find a lossless version of this song, so it keeps playing as it is."
                    return
                }
                // Swap only now that the new stream is in hand, at the
                // position the old one had reached.
                let resumeAt = livePosition(at: .now)
                qualitySource = source
                qualityOverrideEntry = entry.id
                preload?.task.cancel()
                preload = nil
                finishMix()
                clearDeck()
                upcoming = nil
                itemObserver = nil
                cancelSeek()
                player.pause()
                player.removeAllItems()
                position = resumeAt
                install(prepared)
            } catch {
                guard !Task.isCancelled, list.current?.id == entry.id else { return }
                qualityMessage = source == .addonLossless
                    ? "Could not upgrade to lossless: \(error.localizedDescription)"
                    : "Could not restore YouTube quality: \(error.localizedDescription)"
            }
        }
    }

    /// An override belongs to one queue entry; once another song is current
    /// the automatic ladder is back in charge.
    private func resetQualityOverrideIfStale() {
        guard qualityOverrideEntry != list.current?.id else { return }
        qualityOverrideEntry = nil
        qualitySource = .automatic
    }

    // MARK: Loading

    private func move(to index: Int) {
        list.select(index)
        if let track = list.current?.track { sessionPlayed.formUnion(Self.identities(of: track)) }
        guard let upcoming, upcoming.entryID == list.current?.id, upcoming.item.status != .failed,
              (deck ?? player).items().contains(upcoming.item) else {
            return startCurrent()
        }
        loadTask?.cancel()
        finishMix()
        wantsPlay = true
        let isAhead = deck != nil && cue > 0
        if let deck {
            let old = player
            connect(deck)
            old.pause()
            old.removeAllItems()
            deck.automaticallyWaitsToMinimizeStalling = true
            self.deck = nil
        }
        take(upcoming)
        state = .loading
        for item in player.items() where item !== upcoming.item { player.remove(item) }
        // A deck that waited for its cue has to go back; the seek starts it.
        if isAhead { performSeek() } else { startPlayer() }
        sync()
    }

    /// Plays the queue's current entry from its beginning.
    private func startCurrent() {
        resetQualityOverrideIfStale()
        wantsPlay = true
        position = beginning
        resetListening()
        load(fresh: suspect == list.current?.id)
    }

    /// Episodes go on where they were left.
    private var beginning: TimeInterval { list.current.flatMap { podcasts?.resumePosition(in: $0.track) } ?? 0 }

    /// Resolves the current entry and plays it from `position`.
    private func load(fresh: Bool = false, fromBackup: Bool = false) {
        unload()
        usesBackup = fromBackup
        if fresh { retriedAt = position }
        guard let entry = list.current else { return }
        duration = entry.track.duration ?? 0
        state = .loading
        publish()
        loadTask = Task {
            do {
                let song = try await prepare(entry, fresh: fresh, fromBackup: fromBackup)
                // Cancelling happens on this actor, so a late answer can never get past here.
                guard !Task.isCancelled else { return }
                install(song)
            } catch {
                guard !Task.isCancelled else { return }
                failed(entry, wasFresh: fresh, error)
            }
        }
    }

    private func unload() {
        loadTask?.cancel()
        preload?.task.cancel()
        preload = nil
        continuesWithRadio = false
        finishMix()
        song = nil
        upcoming = nil
        clearDeck()
        itemObserver = nil
        cancelSeek()
        player.pause()
        player.removeAllItems()
    }

    /// Direct source: addons are the higher-priority source, YouTube
    /// Music the fallback. Always waits up to 12 seconds for an addon;
    /// Queue only asks addons for the next song, not the tapped one;
    /// Off plays YouTube Music straight away.
    private func automaticResolver(fromBackup: Bool, isQueuedNext: Bool) -> any StreamResolving {
        if fromBackup { return backup ?? resolver }
        guard let addonResolver, let backup else { return resolver }
        let addonFirst = FallbackStreamResolver(sources: [
            DeadlineStreamResolver(source: addonResolver, limit: .seconds(12)), backup,
        ])
        let youTubeFirst = FallbackStreamResolver(sources: [backup, addonResolver])
        return switch settings.directSource {
        case .off: youTubeFirst
        case .queueOnly: isQueuedNext ? addonFirst : youTubeFirst
        case .always: addonFirst
        }
    }

    private func prepare(
        _ entry: QueueEntry, fresh: Bool, fromBackup: Bool = false, source: QualitySource? = nil,
        isQueuedNext: Bool = false
    ) async throws -> PreparedSong {
        // Local files play from disk, offline, whatever the source settings.
        if let local = LocalMusicFiles.stream(for: entry.track) {
            return await PreparedSong(entry, stream: local, isFresh: true)
        }
        // A manual override applies to its own queue entry only.
        let source = source ?? (entry.id == qualityOverrideEntry ? qualitySource : .automatic)
        let resolver: any StreamResolving = switch source {
        case .addonLossless: addonResolver ?? self.resolver
        case .youTube: backup ?? self.resolver
        case .automatic: automaticResolver(fromBackup: fromBackup, isQueuedNext: isQueuedNext)
        }
        // An override means "not the file already on disk": skip the
        // download and the play cache so the chosen source really serves it.
        if !fresh, source == .automatic, let local = downloads.localStream(for: entry.track.id) {
            return await PreparedSong(entry, stream: local, isFresh: false)
        }
        if !fresh, source == .automatic, let cached = playCache?.localStream(for: entry.track.id) {
            return await PreparedSong(entry, stream: cached, isFresh: false)
        }
        let quality: AudioQuality = switch source {
        // An upgrade is lossless at minimum, hi-res when that is the setting.
        case .addonLossless: settings.wifiQuality == .hiRes || settings.wifiQuality == .atmos ? settings.wifiQuality : .lossless
        case .youTube, .automatic:
            network.currentPath.usesInterfaceType(.cellular) ? settings.cellularQuality : settings.wifiQuality
        }
        var isFresh = fresh
        var stream = try await resolver.stream(for: entry.track, quality: quality, fresh: fresh)
        if !fresh, let expiry = stream.expiresAt, expiry < .now {
            isFresh = true
            stream = try await resolver.stream(for: entry.track, quality: quality, fresh: true)
        }
        try Task.checkCancellation()
        return await PreparedSong(entry, stream: stream, isFresh: isFresh)
    }

    private func install(_ prepared: PreparedSong) {
        song = prepared
        schedulePlayCache(prepared)
        measureLoudness(of: prepared)
        applySound()
        if position > 0.5 {
            pendingSeek = position
            seeksWhenReady = true
        } else {
            position = 0
        }
        player.insert(prepared.item, after: nil)
        observe(prepared.item)
        if wantsPlay, !seeksWhenReady { startPlayer() }
        sync()
        prepareNext()
    }

    /// Makes the preloaded song the current one; the player itself is already on it or about to be.
    private func take(_ prepared: PreparedSong) {
        resetQualityOverrideIfStale()
        song = prepared
        schedulePlayCache(prepared)
        measureLoudness(of: prepared)
        upcoming = nil
        forgetPlan()
        suspect = nil
        cancelSeek()
        position = beginning
        if position > 0 {
            pendingSeek = position
            seeksWhenReady = true
        }
        duration = list.current?.track.duration ?? 0
        resetListening()
        observe(prepared.item)
        savePosition()
        prepareNext()
    }

    /// BitChord-style: a song that really plays is kept for offline replay.
    /// Waits a little so a quick skip caches nothing, and never caches on a
    /// Data Saver cellular quality or over cellular the listener has not allowed.
    private func schedulePlayCache(_ prepared: PreparedSong) {
        cacheTask?.cancel()
        guard let playCache, settings.playCacheEnabled, let track = list.current?.track,
              track.podcast == nil, downloads.state(for: track.id) == nil,
              !playCache.isCached(track.id), prepared.media != nil else { return }
        let cellular = network.currentPath.usesInterfaceType(.cellular)
        if cellular, settings.cellularQuality == .low || !settings.downloadsOnCellular { return }
        let entryID = prepared.entryID
        cacheTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, !Task.isCancelled, self.list.current?.id == entryID,
                  self.song?.entryID == entryID, let song = self.song else { return }
            playCache.cache(track, stream: song.stream, media: song.media)
        }
    }

    /// Keeps the player's second item equal to the song that will follow.
    private func prepareNext() {
        arrangeIfNeeded()
        extendWithRadio()
        defer { publish() }
        guard song != nil else { return }
        let target = sleepTimer == .endOfTrack ? nil : list.nextIndex.map { list.entries[$0] }
        if let upcoming, upcoming.entryID != target?.id || upcoming.item.status == .failed || mixes(into: target) != (deck != nil) {
            if upcoming.item.status == .failed { suspect = upcoming.entryID }
            if deck == nil { player.remove(upcoming.item) }
            clearDeck()
            self.upcoming = nil
        }
        if let preload, preload.id != target?.id {
            preload.task.cancel()
            self.preload = nil
        }
        guard let target, upcoming == nil, preload == nil, suspect != target.id else { return }
        preload = (target.id, Task {
            let prepared = try? await prepare(target, fresh: false, isQueuedNext: true)
            guard !Task.isCancelled else { return }
            preload = nil
            guard let prepared, song != nil else {
                suspect = target.id
                return
            }
            upcoming = prepared
            measureLoudness(of: prepared)
            applySound()
            if mixes(into: target) { load(deckWith: prepared) } else { player.insert(prepared.item, after: nil) }
        })
    }


    // MARK: Smart Arrange

    /// Spotify-style: listen to what is coming next (first dozen), then order the queue
    /// as a tempo/key/energy chain from the current song so Automix can land its blends.
    /// Albums played in order are left alone unless shuffled.
    private func arrangeIfNeeded() {
        guard settings.smartArrange, let index = list.index, let current = list.current else {
            if !settings.smartArrange { smartArrangeNote = nil; arrangeSignature = "" }
            return
        }
        let upcoming = Array(list.entries.dropFirst(index + 1))
        guard upcoming.count >= 3, current.track.podcast == nil else { return }
        if !list.isShuffled, let album = current.track.album?.id,
           upcoming.prefix(6).filter({ $0.track.album?.id == album }).count >= 3 {
            smartArrangeNote = nil
            return
        }
        let signature = current.id.uuidString + "|" + upcoming.map { $0.id.uuidString }.joined(separator: ",")
        guard signature != arrangeSignature, arrangeTask == nil else { return }
        arrangeSignature = signature
        let toHear = ([current] + Array(upcoming.prefix(12))).filter { facts[$0.track.id] == nil }
        arrangeTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            for entry in toHear {
                if Task.isCancelled { break }
                self.facts[entry.track.id] = await self.hear(entry) ?? TrackFacts()
            }
            self.arrangeTask = nil
            guard !Task.isCancelled, self.settings.smartArrange,
                  let nowIndex = self.list.index, self.list.current?.id == current.id else { return }
            let nowUpcoming = Array(self.list.entries.dropFirst(nowIndex + 1))
            guard nowUpcoming.map(\.id) == upcoming.map(\.id) else { self.arrangeSignature = ""; return }
            let arranged = SmartArrange.order(
                current: current.track, currentFacts: self.facts[current.track.id], upcoming: nowUpcoming, facts: self.facts
            )
            let gap = SmartArrange.meanTempoGap(currentFacts: self.facts[current.track.id], arranged: arranged, facts: self.facts)
            self.smartArrangeNote = gap.map {
                "Smart Arrange: ordered by tempo, key and energy · average tempo gap \($0.formatted(.number.precision(.fractionLength(0))))%"
            } ?? "Smart Arrange: ordered for smoother transitions"
            if arranged.map(\.id) != nowUpcoming.map(\.id) {
                self.list.reorderUpcoming(arranged.map(\.id))
                self.arrangeSignature = current.id.uuidString + "|" + arranged.map { $0.id.uuidString }.joined(separator: ",")
                self.prepareNext()
            }
        }
    }

    /// Tempo, key and energy from the opening of a song (the end, for the current one).
    private func hear(_ entry: QueueEntry) async -> TrackFacts? {
        guard entry.track.podcast == nil, let prepared = try? await prepare(entry, fresh: false) else { return nil }
        let duration = Self.duration(of: prepared.stream, track: entry.track, item: prepared.item.duration.seconds)
        guard duration >= 30 else { return nil }
        let isCurrent = list.current?.id == entry.id
        let range = isCurrent ? max(0, duration - 45)...duration : 0...min(45, duration)
        let song = SongListener.Song(track: entry.track, source: prepared.stream.source, media: prepared.media, duration: duration)
        guard let samples = try? await SongListener.samples(of: song, in: range) else { return nil }
        let start = range.lowerBound
        guard let analysis = await Task.detached(priority: .utility) { SongAnalyzer.analyze(samples, from: start) }.value else { return nil }
        if let loudness = analysis.integratedLoudness { measuredGain[entry.track.id] = Self.gain(forLoudness: loudness) }
        return TrackFacts(
            bpm: analysis.grid.map { $0.confidence >= 0.3 ? $0.bpm : nil } ?? nil,
            key: analysis.key,
            energy: analysis.meanEnergy(in: range)
        )
    }

    // MARK: Mixing

    private func mixes(into next: QueueEntry?) -> Bool {
        guard let next, let current = list.current, settings.transition != .gapless, next.id != current.id,
              current.track.podcast == nil, next.track.podcast == nil else { return false }
        // Albums played in order keep the joins their artists gave them.
        let album = current.track.album?.id
        return list.isShuffled || album == nil || album != next.track.album?.id
    }

    private func load(deckWith song: PreparedSong) {
        let deck = AVQueuePlayer(playerItem: song.item)
        // Both players start by the clock, which rules out waiting.
        deck.automaticallyWaitsToMinimizeStalling = false
        deck.defaultRate = rate
        self.deck = deck
        forgetPlan()
        cue = 0
    }

    private func clearDeck() {
        deck?.removeAllItems()
        deck = nil
        forgetPlan()
        cue = 0
    }

    private func forgetPlan() {
        planning?.cancel()
        planning = nil
        plan = nil
    }

    private func finishMix() {
        let mix = mix
        self.mix = nil
        mix?.finish()
        if lastMix?.isRunning == true { lastMix?.isRunning = false }
    }

    private var mixStyle: MixStyle {
        // At another speed the tempos no longer say anything.
        settings.transition == .automix
            ? .automatic(length: settings.automixLength, matchesBeats: (settings.matchesBeats || settings.smartAudioAlignment) && rate == 1, intensity: settings.automixIntensity) : .fade(settings.crossfade)
    }

    /// Listens to both songs shortly before it is needed, and again when the settings change.
    private func planMix(into upcoming: PreparedSong, _ style: MixStyle) {
        if style != plannedStyle { forgetPlan() }
        guard planning == nil, let song, let old = list.current?.track, let new = nextTrack else { return }
        plannedStyle = style
        let from = SongListener.Song(track: old, source: song.stream.source, media: song.media, duration: duration)
        let into = SongListener.Song(
            track: new, source: upcoming.stream.source, media: upcoming.media,
            duration: Self.duration(of: upcoming.stream, track: new, item: upcoming.item.duration.seconds)
        )
        planning = Task(priority: .userInitiated) { [listener] in
            let plan = await listener.plan(from: from, to: into, style: style)
            guard !Task.isCancelled else { return }
            self.plan = plan
            if let plan {
                self.facts[old.id] = TrackFacts(bpm: plan.notes.oldBPM, key: plan.notes.oldKey, energy: self.facts[old.id]?.energy)
                self.facts[new.id] = TrackFacts(bpm: plan.notes.newBPM, key: plan.notes.newKey, energy: self.facts[new.id]?.energy)
            }
            // Clear even on failure, so a later tick can listen again instead of fading blind.
            self.planning = nil
        }
    }

    private var nextTrack: Track? { list.nextIndex.map { list.entries[$0].track } }

    private func mixIfDue() {
        guard let deck, let upcoming, mix == nil, pendingSeek == nil, duration > 0, let now = currentTime else { return }
        if upcoming.item.status == .failed { return prepareNext() }
        let style = mixStyle
        // Listen as soon as the next song is loaded: a long blend cues out far from the end,
        // and analysis that starts 90 seconds out often arrives after the cue.
        planMix(into: upcoming, style)
        var plan = self.plan ?? .fade(style.plainLength, from: duration, to: nextTrack?.duration)
        guard upcoming.item.status == .readyToPlay, deck.status == .readyToPlay else { return }
        if now > plan.cueOut {
            // After a jump, or because the next song was slow: whatever still fits.
            let left = duration - now - 0.1
            guard left > 0.3 else { return }
            var late = MixPlan(cueOut: now, length: min(left, plan.length))
            late.notes = plan.notes
            late.notes.outcome = .unheard
            plan = late
        }
        if cue != plan.cueIn {
            cue = plan.cueIn
            deck.seek(to: CMTime(seconds: cue, preferredTimescale: 44_100), toleranceBefore: .zero, toleranceAfter: .zero)
            return
        }
        // Ticks come twice a second.
        guard plan.cueOut - now < 0.75 * Double(rate), upcoming.item.isPlaybackLikelyToKeepUp || upcoming.item.isPlaybackBufferFull else { return }
        start(plan, on: deck, with: upcoming)
    }

    private func start(_ plan: MixPlan, on deck: AVQueuePlayer, with upcoming: PreparedSong) {
        guard let song, let index = list.nextIndex, list.entries[index].id == upcoming.entryID else { return }
        let delay = max(0.05, (plan.cueOut - player.currentTime().seconds) / Double(rate))
        let clock = CMClockGetTime(CMClockGetHostTimeClock())
        deck.volume = 0
        deck.setRate(
            rate * Float(plan.tempo), time: CMTime(seconds: plan.cueIn, preferredTimescale: 44_100),
            atHostTime: clock + CMTime(seconds: delay, preferredTimescale: 1_000_000)
        )
        let old = player
        connect(deck)
        self.deck = nil
        cue = 0
        let before = list.current?.track
        list.select(index)
        state = .loading
        take(upcoming)
        position = plan.cueIn
        if let before, let now = list.current?.track {
            var shown = plan
            if settings.transition == .crossfade { shown.notes.outcome = .crossfade }
            lastMix = MixStatus(
                plan: shown, isAutomatic: settings.transition == .automix, old: before, new: now, start: .now.addingTimeInterval(delay), rate: Double(rate)
            )
        }
        mix = RunningMix(plan, from: (old, song), to: (deck, upcoming), rate: rate, delay: delay) { [weak self] in self?.finishMix() }
        sync()
    }

    private func failed(_ entry: QueueEntry, wasFresh: Bool, _ error: any Error) {
        // A song that has played on since its last retry has earned another: addresses die when the network changes.
        guard wasFresh, position < retriedAt + 10 else { return load(fresh: true) }
        if song != nil, backup != nil, !usesBackup { return load(fresh: true, fromBackup: true) }
        unload()
        state = .failed(error.localizedDescription)
        publish()
        failures += 1
        guard wantsPlay, failures < 3, let index = list.following, index != list.index else {
            wantsPlay = false
            return
        }
        loadTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            list.select(index)
            startCurrent()
        }
    }

    // MARK: Following the player

    private func connect(_ new: AVQueuePlayer) {
        if let ticker { player.removeTimeObserver(ticker) }
        player = new
        player.defaultRate = rate
        playerObservers = [
            player.observe(\.timeControlStatus) { [weak self] _, _ in Task { @MainActor [weak self] in self?.sync() } },
            player.observe(\.currentItem) { [weak self] _, _ in Task { @MainActor [weak self] in self?.sync() } },
            player.observe(\.status) { [weak self] _, _ in Task { @MainActor [weak self] in self?.sync() } },
        ]
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func observe(_ item: AVPlayerItem) {
        itemObserver = item.observe(\.status) { [weak self] _, _ in Task { @MainActor [weak self] in self?.sync() } }
    }

    private func startPlayer() {
        guard !seeksWhenReady else { return }
        guard system?.activateSession() ?? false else { return pause() }
        player.play()
    }

    private var currentTime: TimeInterval? {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : nil
    }

    /// The item knows best, except that AVPlayer reports twice the length for some fragmented files.
    static func duration(of stream: AudioStream, track: Track, item: TimeInterval) -> TimeInterval {
        if let exact = stream.duration { return exact }
        let known = track.duration ?? 0
        guard item.isFinite, item > 0, known <= 0 || item < known * 1.8 else { return known }
        return item
    }

    /// Brings the engine in line with whatever the player has done by itself.
    private func sync() {
        guard let song, let entry = list.current else { return }
        if song.item.status == .failed {
            return failed(entry, wasFresh: song.isFresh, song.item.error ?? LastWaveError.unplayable("This song can't be played."))
        }
        if let upcoming, player.currentItem === upcoming.item {
            guard let index = list.nextIndex, list.entries[index].id == upcoming.entryID else { return startCurrent() }
            list.select(index)
            take(upcoming)
            return sync()
        }
        guard player.items().contains(song.item) else { return ended() }

        let length = Self.duration(of: song.stream, track: entry.track, item: song.item.duration.seconds)
        if length != duration { duration = length }
        // Without this an item that claims to be longer plays silence before it moves on.
        if let exact = song.stream.duration, song.item.duration.seconds > exact + 0.5, !song.item.forwardPlaybackEndTime.isValid {
            song.item.forwardPlaybackEndTime = CMTime(seconds: exact, preferredTimescale: 44_100)
        }
        if seeksWhenReady, song.item.status == .readyToPlay, player.status == .readyToPlay { performSeek() }

        let before = state
        if !wantsPlay {
            state = .paused
        } else if player.timeControlStatus == .playing {
            state = .playing
        } else if player.timeControlStatus == .paused, before == .playing, pendingSeek == nil {
            // Paused by the system, for another app's sound or a lost output.
            system?.sessionWasLost()
            wantsPlay = false
            state = .paused
        } else {
            state = .loading
        }
        publish()
    }

    private func ended() {
        let finishedForGood = sleepTimer == .endOfTrack
        if finishedForGood { sleepTimer = nil }
        if let index = list.nextIndex {
            list.select(index)
            // Moves on without a gap when the next song is waiting on the deck.
            return finishedForGood ? rest() : deck == nil ? startCurrent() : move(to: index)
        }
        rest()
        extendWithRadio()
        if radio != nil, !finishedForGood {
            continuesWithRadio = true
            wantsPlay = true
            state = .loading
            publish()
        }
    }

    /// Stays on the current entry, at its beginning, without loading it.
    private func rest() {
        unload()
        wantsPlay = false
        position = 0
        duration = list.current?.track.duration ?? 0
        resetListening()
        state = .paused
        savePosition()
        publish()
    }

    private func stop() {
        unload()
        wantsPlay = false
        position = 0
        duration = 0
        system?.endSession()
        state = .idle
        publish()
    }

    private func performSeek() {
        seeksWhenReady = false
        seekID += 1
        let id = seekID
        pendingSeek = position
        Task {
            await player.seek(to: CMTime(seconds: position, preferredTimescale: 44_100), toleranceBefore: .zero, toleranceAfter: .zero)
            guard id == seekID else { return }
            pendingSeek = nil
            if wantsPlay, player.timeControlStatus == .paused { startPlayer() }
            sync()
        }
    }

    private func cancelSeek() {
        seekID += 1
        pendingSeek = nil
        seeksWhenReady = false
    }

    private func tick() {
        let now = ContinuousClock.now
        defer { lastTick = now }
        guard state == .playing, song != nil, let track = list.current?.track else { return }
        let before = position
        if pendingSeek == nil, let time = currentTime { position = time }
        defer { mixIfDue() }
        failures = 0
        progress.advance(
            track, from: before, to: position, elapsed: (now - lastTick) / .seconds(1), duration: duration,
            rate: Double(rate), library: library, observer: observer
        )
        if abs(position - lastSavedPosition) >= 5 { savePosition() }
    }

    private func resetListening() {
        // Close out the outgoing play so Stats gets its final heard seconds.
        progress.finish(observer: observer)
        progress = PlayProgress()
        retriedAt = 0
        lastTick = .now
    }

    /// Best Part: analyses the song's energy and seeks to its loudest
    /// sustained stretch (the chorus, usually). Estimated from audio
    /// energy, not from song structure metadata. Cached per song.
    private var bestParts: [Track.ID: TimeInterval] = [:]
    func jumpToBestPart() async -> Bool {
        guard let entry = list.current, entry.track.podcast == nil else { return false }
        if let known = bestParts[entry.track.id] { seek(to: known); return true }
        guard let prepared = try? await prepare(entry, fresh: false) else { return false }
        let total = Self.duration(of: prepared.stream, track: entry.track, item: prepared.item.duration.seconds)
        guard total >= 60, total <= 900 else { return false }
        let song = SongListener.Song(track: entry.track, source: prepared.stream.source, media: prepared.media, duration: total)
        guard let samples = try? await SongListener.samples(of: song, in: 0...total),
              let analysis = await Task.detached(priority: .utility) { SongAnalyzer.analyze(samples, from: 0) }.value,
              !analysis.energy.isEmpty else { return false }
        var best: (time: TimeInterval, energy: Double)?
        var start = 15.0
        while start + 15 <= total {
            if let mean = analysis.meanEnergy(in: start...(start + 15)), best == nil || mean > best!.energy {
                best = (start, mean)
            }
            start += 5
        }
        guard let best else { return false }
        bestParts[entry.track.id] = best.time
        seek(to: best.time)
        return true
    }

    // MARK: Autoplay

    private func extendWithRadio() {
        guard settings.autoplay, allowsAutoplay, list.repeatMode == .off, radio == nil, let index = list.index, index >= list.entries.count - 2,
              let seed = list.entries.last?.track, seed.id != exhaustedSeed, seed.podcast == nil, !seed.isLocal
        else { return }
        radio = Task {
            let found = try? await catalog.radio(for: seed)
            radio = nil
            // Whoever changed the queue meanwhile has their own ending to extend.
            if let found, list.entries.last?.track.id == seed.id {
                var known = Set(list.entries.flatMap { Self.identities(of: $0.track) })
                if settings.dontRepeatCurrentSession { known.formUnion(sessionPlayed) }
                let new = found.filter { track in
                    let names = Self.identities(of: track)
                    guard known.isDisjoint(with: names) else { return false }
                    known.formUnion(names)
                    return true
                }
                if new.isEmpty { exhaustedSeed = seed.id }
                if settings.autoplay, allowsAutoplay, !new.isEmpty { list.append(new, fromAutoplay: true) }
            }
            if continuesWithRadio {
                if let next = list.following { move(to: next) } else { rest() }
            } else if found != nil {
                prepareNext()
            }
        }
    }

    /// The same song often exists as audio and as video, under two IDs.
    private static func identities(of track: Track) -> Set<String> {
        [track.id, "\(track.title)|\(track.primaryArtist)".lowercased()]
    }

    // MARK: Settings and system

    // MARK: Loudness normalization

    /// Correction for one song: the stream's own figure when it has one
    /// (YouTube), else the one measured from its audio, plus the level the
    /// listener picked. Clamped so a quiet song is lifted, never blasted.
    private func loudnessGain(for song: PreparedSong) -> Double {
        guard settings.normalizeLoudness else { return 0 }
        let base = song.stream.gain ?? measuredGain[song.trackID] ?? 0
        return min(max(base + settings.loudnessLevel.offset, -16), 6)
    }

    /// Gain that brings measured loudness to the shared target. RMS of a
    /// loud master sits near -9 dBFS, a quiet one near -18; -12 is between.
    private static func gain(forLoudness loudness: Double) -> Double {
        min(max(-12 - loudness, -10), 6)
    }

    /// Streams without a loudness figure get measured once, from their
    /// opening, in the background; the correction fades in via `applySound`
    /// when it lands, and is remembered for the rest of the session.
    private func measureLoudness(of prepared: PreparedSong) {
        // HLS/Atmos are rendered by the system; no gain can reach them.
        if case .hls = prepared.stream.source { return }
        guard settings.normalizeLoudness, !prepared.stream.quality.isAtmos, prepared.stream.gain == nil,
              measuredGain[prepared.trackID] == nil, !measuringGain.contains(prepared.trackID),
              let entry = list.entries.first(where: { $0.id == prepared.entryID }),
              entry.track.podcast == nil else { return }
        let duration = Self.duration(of: prepared.stream, track: entry.track, item: prepared.item.duration.seconds)
        guard duration >= 20 else { return }
        measuringGain.insert(prepared.trackID)
        let trackID = prepared.trackID
        let song = SongListener.Song(track: entry.track, source: prepared.stream.source, media: prepared.media, duration: duration)
        Task(priority: .utility) { [weak self] in
            defer { self?.measuringGain.remove(trackID) }
            guard let samples = try? await SongListener.samples(of: song, in: 0...min(45, duration)),
                  let analysis = await Task.detached(priority: .utility, operation: { SongAnalyzer.analyze(samples, from: 0) }).value,
                  let loudness = analysis.integratedLoudness, let self else { return }
            measuredGain[trackID] = Self.gain(forLoudness: loudness)
            applySound()
        }
    }

    private func applySound() {
        applyHeadphoneProfileIfRouteChanged()
        let headphones = SystemControls.headphones.flatMap { settings.headphones[$0] }
        for song in [song, upcoming].compactMap(\.self) {
            song.equalizer.set(
                settings.equalizer, headphones: headphones, trackGain: loudnessGain(for: song),
                vocalCut: settings.vocalCut, stereoWidth: settings.stereoWidth,
                parametric: settings.parametricEnabled ? settings.parametricFilters : [],
                parametricPreamp: settings.parametricEnabled ? settings.parametricPreamp : 0,
                pitchSemitones: settings.pitchSemitones
            )
        }
    }

    /// When different headphones connect, their saved equalizer and volume
    /// come back. Runs from `applySound`, which route changes already call;
    /// the route guard keeps the equalizer write from looping back here.
    private func applyHeadphoneProfileIfRouteChanged() {
        let route = SystemControls.headphones
        guard route != profiledRoute else { return }
        profiledRoute = route
        guard settings.headphoneAutoApply, let route,
              let profile = settings.headphoneSoundProfiles[route] else { return }
        HeadphoneProfiles.apply(profile, to: settings)
    }

    private func watch() {
        withObservationTracking {
            _ = (settings.equalizer, settings.headphones, settings.normalizeLoudness, settings.loudnessLevel, settings.autoplay, settings.transition, settings.vocalCut, settings.stereoWidth, settings.smartArrange, settings.automixIntensity, settings.parametricEnabled, settings.parametricFilters, settings.parametricPreamp, settings.pitchSemitones)
            _ = list.current.map { library.isLiked($0.track.id) }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.watch()
                self?.applySound()
                self?.prepareNext()
            }
        }
    }

    /// For the song after this one too, so that its cover is there when it starts.
    private func findCovers() {
        guard let covers else { return }
        for index in [list.index, list.following].compactMap(\.self) where coverSearches.insert(list.entries[index].id).inserted {
            let track = list.entries[index].track
            if let known = covers.found[track.id] {
                list.setCover(known, of: track.id)
                continue
            }
            Task {
                guard let url = await covers.cover(for: track), await ArtworkLoader.shared.image(for: url, side: 420) != nil else { return }
                list.setCover(url, of: track.id)
                publish()
            }
        }
    }

    private func publish() {
        findCovers()
        guard let track = list.current?.track else {
            system?.clear()
            return
        }
        system?.show(SystemControls.Status(
            track: track, position: state == .playing ? livePosition(at: .now) : position, duration: duration,
            rate: state == .playing ? rate : 0, defaultRate: rate,
            isLiked: library.isLiked(track.id), hasNext: list.following != nil
        ))
    }

    private func perform(_ command: SystemControls.Command) {
        switch command {
        case .play: resume()
        case .pause: pause()
        case .toggle: togglePlayPause()
        case .next: next()
        case .previous: previous()
        case .seek(let target): seek(to: target)
        case .like:
            if let track = current { library.setLiked(track, !library.isLiked(track.id)) }
        }
    }

    private func handle(_ event: SystemControls.SessionEvent) {
        switch event {
        case .interrupted:
            let wasPlaying = wantsPlay
            system?.sessionWasLost()
            pause()
            resumesAfterInterruption = wasPlaying
        case .interruptionEnded(let shouldResume):
            if shouldResume, resumesAfterInterruption { resume() }
            resumesAfterInterruption = false
            keepAwake()
        case .outputRemoved:
            pause()
            applySound()
        case .outputChanged:
            applySound()
        case .servicesReset:
            // Every audio object of the old server is dead.
            let wasPlaying = wantsPlay
            unload()
            connect(AVQueuePlayer())
            system?.sessionWasLost()
            if list.current != nil { state = .paused }
            if wasPlaying { resume() }
        case .enteredBackground:
            savePosition()
            isInBackground = true
            keepAwake()
        case .enteringForeground:
            isInBackground = false
            keepAwake()
        }
    }

    private func keepAwake() { system?.keepAwake(staysAwake && isInBackground && state != .playing) }

    // MARK: Saving

    private func saveQueue() { store.save(list) }

    private func savePosition() {
        lastSavedPosition = position
        store.save(position: position, of: list.current?.id)
        if let track = list.current?.track, track.podcast != nil { podcasts?.record(position, of: duration, in: track) }
    }
}
