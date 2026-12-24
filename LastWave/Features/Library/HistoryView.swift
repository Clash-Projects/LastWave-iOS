import SwiftUI

struct HistoryView: View {
    @Environment(AppServices.self) private var services
    @State private var filter = ""
    @State private var isClearing = false

    var body: some View {
        EqualizerView().onAppear {
            services.settings.equalizer.isEnabled = true
            services.settings.equalizer.gains = [6, 5, 4, 2.5, 1, 0, -2, -3.5, -1, 3]
            services.settings.equalizer.preamp = -4
        }
        .onDisappear { services.settings.equalizer = EqualizerSettings() }
    }

    @ViewBuilder var realBody: some View {
        let history = services.library.history
        let days = historyDays(history, filter: filter)
        let shown = days.flatMap(\.entries)
        Group {
            if history.isEmpty {
                ContentUnavailableView("No History", systemImage: "clock", description: Text("Songs you play will appear here."))
            } else {
                List {
                    if filter.isEmpty {
                        PlayButtons(tracks: shown.map(\.track))
                    }
                    ForEach(days) { day in
                        ListHeading(title(of: day.id))
                        ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                            TrackRow(track: entry.track) {
                                services.player.play(shown.map(\.track), startingAt: shown.firstIndex { $0.id == entry.id } ?? 0)
                            }
                            .cardRow(index: index, count: day.entries.count)
                        }
                    }
                }
                .waveList()
                .overlay {
                    if days.isEmpty { ContentUnavailableView.search(text: filter) }
                }
                .songFilter($filter, count: history.count)
                .toolbar {
                    Button("Clear") { isClearing = true }
                        .confirmationDialog("Clear your listening history?", isPresented: $isClearing, titleVisibility: .visible) {
                            Button("Clear History", role: .destructive) { services.library.clearHistory() }
                        }
                }
            }
        }
        .wavePage()
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func title(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .complete, time: .omitted)
    }
}
