import SwiftUI

extension EdgeInsets {
    static let listRow = EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin)
}

/// Play and Shuffle above song rows that can be sorted, filtered, removed and, in stored order, moved.
struct SongList<Header: View>: View {
    let tracks: [Track]
    let sort: SongSort
    /// Offsets into `tracks`, whatever is shown.
    let remove: (IndexSet) -> Void
    var move: ((IndexSet, Int) -> Void)?
    @ViewBuilder let header: Header

    @Environment(AppServices.self) private var services
    @State private var filter = ""
    @State private var moves = 0

    var body: some View {
        let items = songListItems(tracks, sort: sort, filter: filter)
        let shown = items.map(\.track)
        List {
            if filter.isEmpty {
                Group {
                    header
                    if !tracks.isEmpty {
                        PlayButtons(tracks: shown).padding(.vertical, 12).listRowSeparator(.hidden)
                    }
                }
                .listRowInsets(.listRow)
            }
            ForEach(items) { item in
                TrackRow(track: item.track) {
                    services.player.play(shown, startingAt: items.firstIndex { $0.id == item.id } ?? 0)
                }
                .listRowInsets(.listRow)
            }
            .onDelete { offsets in remove(IndexSet(offsets.map { items[$0].index })) }
            .onMove(perform: moveAction)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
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
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
    }

    @ViewBuilder
    private var buttons: some View {
        Button { start(shuffled: false) } label: {
            label("Play", symbol: "play.fill").foregroundStyle(Color(.systemBackground))
        }
        .prominentAction()
        Button { start(shuffled: true) } label: { label("Shuffle", symbol: "shuffle") }
            .secondaryAction()
    }

    private func label(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.headline)
            .lineLimit(1)
            // The button style adds 7 pt above and below, which makes 48.
            .frame(maxWidth: .infinity, minHeight: 34)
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

/// Section title as a normal list row, so it scrolls away instead of sticking to the top.
struct ListHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
            .padding(.top, Metrics.sectionGap)
            .padding(.bottom, 12)
            .listRowInsets(.listRow)
            .listRowSeparator(.hidden)
    }
}
