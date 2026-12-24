import SwiftUI

struct HistoryView: View {
    @Environment(AppServices.self) private var services
    @State private var filter = ""
    @State private var isClearing = false

    var body: some View {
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
                            .padding(.vertical, 12)
                            .listRowInsets(.listRow)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(days) { day in
                        Section(title(of: day.id)) {
                            ForEach(day.entries) { entry in
                                TrackRow(track: entry.track) {
                                    services.player.play(shown.map(\.track), startingAt: shown.firstIndex { $0.id == entry.id } ?? 0)
                                }
                                .listRowInsets(.listRow)
                            }
                        }
                    }
                }
                .listStyle(.plain)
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
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.large)
    }

    private func title(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .complete, time: .omitted)
    }
}
