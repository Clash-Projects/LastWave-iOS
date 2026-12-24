import Foundation
import Testing
@testable import LastWave

private func tracks(_ names: String) -> [Track] { names.map { Track(id: String($0), title: String($0), artists: []) } }
private func order(_ queue: PlayQueue) -> String { queue.entries.map(\.track.id).joined() }
private func makeQueue(_ names: String, at index: Int, repeating mode: RepeatMode = .off) -> PlayQueue {
    var queue = PlayQueue()
    queue.replace(with: tracks(names), startingAt: index)
    queue.repeatMode = mode
    return queue
}

struct PlayQueueTests {
    @Test func whatComesNext() {
        #expect(makeQueue("abc", at: 1).nextIndex == 2)
        #expect(makeQueue("abc", at: 2).nextIndex == nil)
        #expect(makeQueue("abc", at: 2, repeating: .all).nextIndex == 0)
        #expect(makeQueue("abc", at: 0, repeating: .all).preceding == 2)
        #expect(makeQueue("abc", at: 0).preceding == nil)
        // The skip button leaves a repeated song, the song's own end does not.
        #expect(makeQueue("abc", at: 1, repeating: .one).nextIndex == 1)
        #expect(makeQueue("abc", at: 1, repeating: .one).following == 2)
        #expect(PlayQueue().nextIndex == nil)
    }

    @Test func shuffleKeepsTheCurrentSongAndComesBack() {
        var queue = makeQueue("abcdefgh", at: 3)
        queue.setShuffled(true)
        #expect(queue.index == 0)
        #expect(queue.current?.track.id == "d")
        #expect(order(queue).sorted() == "abcdefgh".sorted())
        queue.playNext(tracks("x"))
        #expect(queue.entries[1].track.id == "x")
        queue.append(tracks("y"))
        for entry in queue.entries where entry.track.id == "b" { queue.remove(entry.id) }
        queue.setShuffled(false)
        #expect(order(queue) == "acdxefghy")
        #expect(queue.current?.track.id == "d")
    }

    @Test func removing() {
        var queue = makeQueue("abcd", at: 1)
        queue.remove(queue.entries[0].id)
        #expect(queue.current?.track.id == "b")
        queue.remove(queue.entries[0].id)
        #expect(queue.current?.track.id == "c")
        queue.select(1)
        queue.remove(queue.entries[1].id)
        #expect(queue.current?.track.id == "c")
        queue.remove(queue.entries[0].id)
        #expect(queue.current == nil)
        #expect(queue.entries.isEmpty)

        var looping = makeQueue("abc", at: 2, repeating: .all)
        looping.remove(looping.entries[2].id)
        #expect(looping.current?.track.id == "a")
    }

    @Test(arguments: [(IndexSet(integer: 0), 3, "bcad"), (IndexSet(integer: 3), 0, "dabc"), (IndexSet([0, 2]), 4, "bdac"), (IndexSet(integer: 1), 1, "abcd")])
    func moving(source: IndexSet, destination: Int, expected: String) {
        var queue = makeQueue("abcd", at: 1)
        queue.move(fromOffsets: source, toOffset: destination)
        #expect(order(queue) == expected)
        #expect(queue.current?.track.id == "b")
    }

    @Test func badOffsetsAreIgnored() {
        var queue = makeQueue("ab", at: 0)
        queue.move(fromOffsets: IndexSet(integer: 5), toOffset: 0)
        queue.move(fromOffsets: IndexSet(integer: 0), toOffset: 9)
        queue.select(7)
        #expect(order(queue) == "ab")
        #expect(queue.index == 0)
    }

    @Test func survivesSaving() throws {
        var queue = makeQueue("abcdef", at: 2, repeating: .all)
        queue.setShuffled(true)
        queue.append(tracks("r"), fromAutoplay: true)
        queue.move(fromOffsets: IndexSet(integer: 6), toOffset: 1)
        var restored = try JSONDecoder().decode(PlayQueue.self, from: JSONEncoder().encode(queue))
        #expect(restored == queue)
        #expect(restored.entries.filter(\.isFromAutoplay).map(\.track.id) == ["r"])
        restored.setShuffled(false)
        #expect(order(restored) == "abcdefr")
    }
}
