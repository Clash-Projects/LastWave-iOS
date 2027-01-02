import Foundation

/// Queue order and position, without any playback.
struct PlayQueue: Codable, Equatable, Sendable {
    private(set) var entries: [QueueEntry] = []
    private(set) var index: Int?
    private(set) var isShuffled = false
    var repeatMode: RepeatMode = .off
    /// Entry IDs in their unshuffled order; only meaningful while shuffled.
    private var original: [QueueEntry.ID] = []

    var current: QueueEntry? { index.map { entries[$0] } }

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decode([QueueEntry].self, forKey: .entries)
        index = try container.decodeIfPresent(Int.self, forKey: .index).flatMap { entries.indices.contains($0) ? $0 : nil }
        isShuffled = try container.decode(Bool.self, forKey: .isShuffled)
        repeatMode = try container.decode(RepeatMode.self, forKey: .repeatMode)
        original = try container.decode([QueueEntry.ID].self, forKey: .original)
    }

    mutating func replace(with tracks: [Track], startingAt start: Int) {
        let wasShuffled = isShuffled
        entries = tracks.map { QueueEntry(track: $0) }
        index = entries.isEmpty ? nil : min(max(0, start), entries.count - 1)
        original = []
        isShuffled = false
        setShuffled(wasShuffled)
    }

    /// Where playback goes when the current song ends by itself.
    var nextIndex: Int? { repeatMode == .one ? index : following }

    /// Where the skip button goes: repeating one song does not hold it back.
    var following: Int? {
        guard let index else { return nil }
        if index + 1 < entries.count { return index + 1 }
        return repeatMode == .off ? nil : 0
    }

    var preceding: Int? {
        guard let index else { return nil }
        if index > 0 { return index - 1 }
        return repeatMode == .off ? nil : entries.count - 1
    }

    mutating func setCover(_ url: URL, of id: Track.ID) {
        for index in entries.indices where entries[index].track.id == id { entries[index].track.artworkURL = url }
    }

    mutating func select(_ newIndex: Int) {
        if entries.indices.contains(newIndex) { index = newIndex }
    }

    mutating func playNext(_ tracks: [Track]) {
        let added = tracks.map { QueueEntry(track: $0) }
        if isShuffled {
            let place = current.flatMap { original.firstIndex(of: $0.id) }.map { $0 + 1 } ?? original.count
            original.insert(contentsOf: added.map(\.id), at: place)
        }
        entries.insert(contentsOf: added, at: index.map { $0 + 1 } ?? 0)
        if index == nil, !entries.isEmpty { index = 0 }
    }

    mutating func append(_ tracks: [Track], fromAutoplay: Bool = false) {
        let added = tracks.map { QueueEntry(track: $0, isFromAutoplay: fromAutoplay) }
        entries += added
        if isShuffled { original += added.map(\.id) }
        if index == nil, !entries.isEmpty { index = 0 }
    }

    /// Removing the current entry selects the one that takes its place, or the new last one when there is none.
    mutating func remove(_ id: QueueEntry.ID) {
        guard let position = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: position)
        original.removeAll { $0 == id }
        guard let index else { return }
        if position < index { self.index = index - 1 }
        if position == index, index == entries.count {
            self.index = entries.isEmpty ? nil : repeatMode == .off ? index - 1 : 0
        }
    }

    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard source.allSatisfy(entries.indices.contains), (0...entries.count).contains(destination) else { return }
        let playing = current?.id
        let moved = source.map { entries[$0] }
        for position in source.reversed() { entries.remove(at: position) }
        entries.insert(contentsOf: moved, at: destination - source.count(in: 0..<destination))
        index = entries.firstIndex { $0.id == playing }
    }

    /// Smart Arrange: replace the order after the current entry; history and current stay.
    mutating func reorderUpcoming(_ ids: [QueueEntry.ID]) {
        guard let index else { return }
        let upcoming = Array(entries.dropFirst(index + 1))
        let byID = Dictionary(upcoming.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let arranged = ids.compactMap { byID[$0] }
        guard arranged.count == upcoming.count else { return }
        entries = Array(entries.prefix(index + 1)) + arranged
        if isShuffled { original = entries.map(\.id) }
    }

    mutating func setShuffled(_ on: Bool) {
        guard on != isShuffled else { return }
        isShuffled = on
        let playing = current
        if on {
            original = entries.map(\.id)
            entries.removeAll { $0.id == playing?.id }
            entries.shuffle()
            if let playing { entries.insert(playing, at: 0) }
        } else {
            let places = Dictionary(original.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            entries.sort { places[$0.id, default: .max] < places[$1.id, default: .max] }
            original = []
        }
        index = entries.firstIndex { $0.id == playing?.id }
    }
}
