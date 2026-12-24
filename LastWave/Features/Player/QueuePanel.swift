import SwiftUI

/// The queue as the panel shows it. `upNext` and `autoplay` follow the current song in play order.
struct QueueSections: Equatable {
    let history: [QueueEntry]
    let upNext: [QueueEntry]
    /// The songs autoplay added at the end. One that was moved between chosen songs counts as chosen.
    let autoplay: [QueueEntry]
    /// Position of the first `upNext` entry in the player's queue.
    let upNextStart: Int

    var autoplayStart: Int { upNextStart + upNext.count }

    init(queue: [QueueEntry], currentIndex: Int?, showsAutoplay: Bool) {
        upNextStart = currentIndex.map { min($0 + 1, queue.count) } ?? 0
        history = Array(queue.prefix(max(0, upNextStart - 1)))
        let upcoming = queue[upNextStart...]
        let added = showsAutoplay ? upcoming.reversed().prefix { $0.isFromAutoplay }.count : 0
        upNext = Array(upcoming.dropLast(added))
        autoplay = Array(upcoming.suffix(added))
    }
}

struct QueuePanel: View {
    var body: some View {
        VStack(spacing: 8) {
            QueueModes()
            QueueList()
        }
    }
}

// MARK: - Modes

private struct QueueModes: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let player = services.player
        let settings = services.settings
        HStack(spacing: 8) {
            mode("Shuffle", symbol: "shuffle", isOn: player.isShuffled) { player.setShuffled(!player.isShuffled) }
            mode("Repeat", symbol: player.repeatMode == .one ? "repeat.1" : "repeat", isOn: player.repeatMode != .off) {
                switch player.repeatMode {
                case .off: player.setRepeatMode(.all)
                case .all: player.setRepeatMode(.one)
                case .one: player.setRepeatMode(.off)
                }
            }
            .accessibilityValue(repeatValue(player.repeatMode))
            mode("Autoplay", symbol: "infinity", isOn: settings.autoplay) { settings.autoplay.toggle() }
            Menu { SleepTimerOptions() } label: {
                ModeCapsule(symbol: "moon.zzz.fill", isOn: player.sleepTimer != nil)
            }
            .accessibilityLabel("Sleep Timer")
            .accessibilityAddTraits(player.sleepTimer != nil ? .isSelected : [])
        }
    }

    private func mode(_ title: LocalizedStringKey, symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { ModeCapsule(symbol: symbol, isOn: isOn) }
            .buttonStyle(PressStyle())
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func repeatValue(_ mode: RepeatMode) -> Text {
        switch mode {
        case .off: Text("Off")
        case .all: Text("All Songs")
        case .one: Text("This Song")
        }
    }
}

private struct ModeCapsule: View {
    let symbol: String
    let isOn: Bool

    var body: some View {
        let icon = Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .contentTransition(.symbolEffect(.replace))
            .animation(.snappy, value: symbol)
            .foregroundStyle(isOn ? .black : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
        Group {
            if isOn {
                icon.background(.white, in: .capsule)
            } else {
                icon.floatingGlass(in: .capsule, interactive: true)
            }
        }
        .frame(height: Metrics.minTapTarget)
        .contentShape(.rect)
    }
}

// MARK: - List

private struct QueueList: View {
    private enum Anchor { case upNext }

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moves = 0

    var body: some View {
        let player = services.player
        let sections = QueueSections(queue: player.queue, currentIndex: player.currentIndex, showsAutoplay: services.settings.autoplay)
        ScrollViewReader { scroller in
            List {
                // Headings are rows: a pinned header would float over the songs with nothing behind it.
                Group {
                    if !sections.history.isEmpty {
                        heading("History")
                        ForEach(sections.history) { QueueRow(entry: $0, canMove: false) }
                            .onDelete { remove($0, from: sections.history) }
                    }
                    heading("Playing Next").id(Anchor.upNext)
                    if sections.upNext.isEmpty, sections.autoplay.isEmpty {
                        Text("Nothing after this song.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.vertical, 8)
                    }
                    ForEach(sections.upNext) { QueueRow(entry: $0, canMove: true) }
                        .onMove { move($0, to: $1, start: sections.upNextStart) }
                        .onDelete { remove($0, from: sections.upNext) }
                    if !sections.autoplay.isEmpty {
                        heading("Autoplay")
                        ForEach(sections.autoplay) { QueueRow(entry: $0, canMove: true) }
                            .onMove { move($0, to: $1, start: sections.autoplayStart) }
                            .onDelete { remove($0, from: sections.autoplay) }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
            }
            // History waits above, reached by scrolling up.
            .onAppear { scroller.scrollTo(Anchor.upNext, anchor: .top) }
            .onChange(of: player.currentEntry?.id) {
                withAnimation(reduceMotion ? nil : .smooth) { scroller.scrollTo(Anchor.upNext, anchor: .top) }
            }
        }
        .sensoryFeedback(.selection, trigger: moves)
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.headline)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func move(_ source: IndexSet, to destination: Int, start: Int) {
        services.player.moveQueue(fromOffsets: IndexSet(source.map { $0 + start }), toOffset: destination + start)
        moves += 1
    }

    private func remove(_ offsets: IndexSet, from entries: [QueueEntry]) {
        for offset in offsets { services.player.removeFromQueue(entries[offset].id) }
    }
}

private struct QueueRow: View {
    let entry: QueueEntry
    let canMove: Bool

    @Environment(AppServices.self) private var services

    var body: some View {
        let track = entry.track
        Button { services.player.jump(to: entry.id) } label: {
            HStack(spacing: 12) {
                Artwork(url: track.artworkURL, side: Metrics.rowArtwork)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(track.title).font(.body)
                        if track.isExplicit { ExplicitBadge() }
                    }
                    Text(track.artistLine)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if canMove {
                    // Shows that the row can be dragged; the list does the dragging.
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.white.opacity(0.5))
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
