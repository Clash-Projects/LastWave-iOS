import Foundation

/// What to change so that a list here and the same list on YouTube Music agree. Only a song that both sides
/// once had can count as removed; everything else is new and gets added.
struct SyncMerge: Equatable {
    /// What both sides are known to have had.
    struct Memory: Codable, Equatable {
        var known: Set<Track.ID> = []
        /// Sent to YouTube Music, but not seen there yet.
        var sent: Set<Track.ID> = []
        var all: Set<Track.ID> { known.union(sent) }
    }

    var addHere: Set<Track.ID>
    var removeHere: Set<Track.ID>
    var addThere: [Track.ID]
    var removeThere: Set<Track.ID>
    /// To be kept once the changes are made.
    var memory: Memory

    /// `isRemoteReliable` false means that songs may be there without having been seen, so none counts as removed.
    init(local: [Track.ID], remote: Set<Track.ID>, memory old: Memory, isRemoteReliable: Bool) {
        let here = Set(local)
        // An empty answer is far more often a mistake than a list somebody emptied.
        let isReliable = isRemoteReliable && !(remote.isEmpty && !old.known.isEmpty)
        let removedThere = isReliable ? old.known.subtracting(remote) : []

        addHere = remote.subtracting(here).subtracting(old.all)
        removeHere = here.intersection(removedThere)
        removeThere = remote.intersection(old.all.subtracting(here))
        var seen = Set<Track.ID>()
        addThere = local.filter { !remote.contains($0) && !old.all.contains($0) && seen.insert($0).inserted }

        memory = Memory(
            known: remote.intersection(here).union(addHere).union(isReliable ? [] : old.known.intersection(here)),
            sent: old.sent.intersection(here).subtracting(remote).union(addThere)
        )
    }
}
