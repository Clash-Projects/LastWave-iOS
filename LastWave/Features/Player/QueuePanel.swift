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
        VStack(spacing: 8) {
        HStack(spacing: Metrics.connectedGap) {
            Button { settings.smartArrange.toggle() } label: { label("Smart Arrange", symbol: "wand.and.stars") }
                .buttonStyle(PlayerButtonStyle(shape: .leading, height: 48, isOn: settings.smartArrange))
                .accessibilityAddTraits(settings.smartArrange ? .isSelected : [])
            Button { settings.autoplay.toggle() } label: { label("Autoplay", symbol: "infinity") }
                .buttonStyle(PlayerButtonStyle(shape: .leading, height: 48, isOn: settings.autoplay))
                .accessibilityAddTraits(settings.autoplay ? .isSelected : [])
            Menu { SleepTimerOptions() } label: { label("Sleep Timer", symbol: "moon.zzz.fill") }
                .menuStyle(.button)
                .buttonStyle(PlayerButtonStyle(shape: .trailing, height: 48, isOn: player.sleepTimer != nil))
                .accessibilityAddTraits(player.sleepTimer != nil ? .isSelected : [])
        }
        .padding(.horizontal, Metrics.margin)
        if settings.smartArrange, let note = player.smartArrangeNote {
            Text(note)
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.margin)
        }
        }
    }

    private func label(_ title: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title).waveFont(.label).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 8)
    }
}

// MARK: - List

private struct QueueList: View {
    private enum Anchor { case upNext }

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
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
                        rows(sections.history, canMove: false)
                            .onDelete { remove($0, from: sections.history) }
                    }
                    heading("Playing Next").id(Anchor.upNext)
                    if sections.upNext.isEmpty, sections.autoplay.isEmpty {
                        Text("Nothing after this song.")
                            .font(.subheadline)
                            .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                            .padding(.vertical, 8)
                            .listRowBackground(Color.clear)
                    }
                    rows(sections.upNext, canMove: true)
                        .onMove { move($0, to: $1, start: sections.upNextStart) }
                        .onDelete { remove($0, from: sections.upNext) }
                    if !sections.autoplay.isEmpty {
                        heading("Autoplay")
                        rows(sections.autoplay, canMove: true)
                            .onMove { move($0, to: $1, start: sections.autoplayStart) }
                            .onDelete { remove($0, from: sections.autoplay) }
                    }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .listRowSpacing(Metrics.connectedGap)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.rowFill, .white.opacity(PlayerInk.queueRow(in: scheme)))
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

    private func heading(_ title: String) -> some View {
        WaveSectionTitle(title)
            .padding(.top, 16)
            .padding(.bottom, 10)
            .listRowBackground(Color.clear)
    }

    private func rows(_ entries: [QueueEntry], canMove: Bool) -> some DynamicViewContent {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            QueueRow(entry: entry, canMove: canMove)
                .tintedListRow(index: index, count: entries.count)
        }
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
                Artwork(track: track, side: Metrics.rowArtwork)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(track.title).font(.body)
                        if track.isExplicit { ExplicitBadge() }
                    }
                    Text(track.artistLine)
                        .font(.subheadline)
                        .foregroundStyle(Color.primary.opacity(PlayerInk.queueSecondary))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if canMove {
                    // Shows that the row can be dragged; the list does the dragging.
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
