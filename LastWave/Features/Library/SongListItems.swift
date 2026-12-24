import Foundation

enum SongSort: String, CaseIterable, Identifiable {
    /// The order the songs are stored in.
    case original
    case title, artist, album
    var id: Self { self }
}

/// One row of a song list.
struct SongListItem: Identifiable, Hashable {
    /// Unique even when a playlist holds the same song twice.
    let id: String
    /// Place in the stored list, whatever the sorting and filter.
    let index: Int
    let track: Track
}

func songListItems(_ tracks: [Track], sort: SongSort, filter: String) -> [SongListItem] {
    var copies: [Track.ID: Int] = [:]
    let items = tracks.enumerated().map { index, track in
        let copy = copies[track.id, default: 0]
        copies[track.id] = copy + 1
        return SongListItem(id: "\(track.id)/\(copy)", index: index, track: track)
    }.filter { $0.track.matches(filter) }

    func sorted(by key: (Track) -> String) -> [SongListItem] {
        items.sorted { key($0.track).localizedStandardCompare(key($1.track)) == .orderedAscending }
    }
    switch sort {
    case .original: return items
    case .title: return sorted { $0.title }
    case .artist: return sorted { $0.artistLine }
    case .album:
        let known = sorted { $0.album?.title ?? "" }
        return known.filter { $0.track.album != nil } + known.filter { $0.track.album == nil }
    }
}

struct HistoryDay: Identifiable, Hashable {
    /// Midnight at the start of the day.
    let id: Date
    var entries: [HistoryEntry]
}

/// Expects the newest entry first, as the library keeps them.
func historyDays(_ history: [HistoryEntry], filter: String = "", calendar: Calendar = .current) -> [HistoryDay] {
    var days: [HistoryDay] = []
    for entry in history where entry.track.matches(filter) {
        let day = calendar.startOfDay(for: entry.playedAt)
        if days.last?.id == day {
            days[days.count - 1].entries.append(entry)
        } else {
            days.append(HistoryDay(id: day, entries: [entry]))
        }
    }
    return days
}

func songCount(_ count: Int) -> String {
    count == 1 ? "1 song" : "\(count.formatted()) songs"
}

private extension Track {
    func matches(_ filter: String) -> Bool {
        let filter = filter.trimmingCharacters(in: .whitespaces)
        return filter.isEmpty || [title, artistLine, album?.title ?? ""].contains { $0.localizedStandardContains(filter) }
    }
}
