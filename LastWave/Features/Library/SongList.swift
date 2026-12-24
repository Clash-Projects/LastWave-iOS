import SwiftUI

/// Play and Shuffle above song rows that can be sorted, filtered, removed and, in stored order, moved.
struct SongList<Header: View>: View {
    let tracks: [Track]
    let sort: SongSort
    /// Offsets into `tracks`, whatever is shown.
    let remove: (IndexSet) -> Void
    var move: ((IndexSet, Int) -> Void)?
    /// Rows of a `waveList`.
    @ViewBuilder let header: Header

    @Environment(AppServices.self) private var services
    @State private var filter = ""
    @State private var moves = 0

    var body: some View {
        let items = songListItems(tracks, sort: sort, filter: filter)
        let shown = items.map(\.track)
        List {
            if filter.isEmpty {
                header
                if !tracks.isEmpty { PlayButtons(tracks: shown) }
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                TrackRow(track: item.track) { services.player.play(shown, startingAt: index) }
                    .cardRow(index: index, count: items.count, isPadded: true)
            }
            .onDelete { offsets in remove(IndexSet(offsets.map { items[$0].index })) }
            .onMove(perform: moveAction)
        }
        .waveList()
        .overlay {
            if items.isEmpty, !filter.isEmpty { ContentUnavailableView.search(text: filter) }
        }
        .sensoryFeedback(.selection, trigger: moves)
        .songFilter($filter, count: tracks.count)
    }

    private var moveAction: ((IndexSet, Int) -> Void)? {
        guard let move, sort == .original, filter.isEmpty else { return nil }
        return { source, destination in
            move(source, destination)
            moves += 1
        }
    }
}

extension View {
    /// A search field for lists too long to look through.
    @ViewBuilder
    func songFilter(_ text: Binding<String>, count: Int) -> some View {
        // Stays while text is in it, or removing a song could hide the field and leave the list filtered.
        if count > 20 || !text.wrappedValue.isEmpty {
            searchable(text: text, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Find in Songs")
        } else {
            self
        }
    }
}

/// Play and Shuffle as a row of a `waveList`.
struct PlayButtons: View {
    let tracks: [Track]

    @Environment(AppServices.self) private var services
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var starts = 0

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { buttons }
            VStack(spacing: 12) { buttons }
        }
        .frame(maxWidth: sizeClass == .regular ? 2 * Metrics.cardArtwork : .infinity)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
        .openRow()
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Play", systemImage: "play.fill") { start(shuffled: false) }
            .buttonStyle(WavePillStyle(fillsWidth: true))
        Button("Shuffle", systemImage: "shuffle") { start(shuffled: true) }
            .buttonStyle(WavePillStyle(isProminent: false, fillsWidth: true))
    }

    private func start(shuffled: Bool) {
        guard let first = shuffled ? tracks.indices.randomElement() : tracks.indices.first else { return }
        services.player.play(tracks, startingAt: first)
        services.player.setShuffled(shuffled)
        starts += 1
    }
}

struct SongSortPicker: View {
    @Binding var sort: SongSort
    /// What the stored order means in this list.
    let originalName: String

    var body: some View {
        Picker("Sort By", systemImage: "arrow.up.arrow.down", selection: $sort) {
            ForEach(SongSort.allCases) { sort in
                Text(sort == .original ? originalName : sort.rawValue.capitalized).tag(sort)
            }
        }
        .pickerStyle(.menu)
    }
}
