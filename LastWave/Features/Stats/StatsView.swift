import SwiftUI

struct StatsView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.scenePhase) private var scenePhase
    /// `StatsSource` as JSON; nil until the user picks one.
    @AppStorage("statsSource") private var savedSource: Data?
    @State private var model = StatsModel()
    @State private var range = StatsRange.month
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var attempt = 0

    /// Everything that asks for new numbers when it changes.
    private struct Trigger: Hashable {
        var key: StatsModel.Key
        var revision: Int
        var accounts: [ScrobbleAccount]
        var day: Date
        var attempt: Int
    }

    private var accounts: [ScrobbleAccount] { services.scrobbler.accounts }

    private var source: StatsSource {
        .resolve(chosen: savedSource.flatMap { try? JSONDecoder().decode(StatsSource.self, from: $0) }, accounts: accounts)
    }

    private var sources: [StatsSource] { [.local] + accounts.map { .service($0.service) } }

    private var key: StatsModel.Key {
        StatsModel.Key(source: source, username: accounts.first { source == .service($0.service) }?.username, range: range)
    }

    var body: some View {
        let key = key
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionGap) {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    WaveSegments(options: StatsRange.allCases, selection: $range, title: \.title)
                    if let note = note(for: key) {
                        Label(note, systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(Color.waveSecondary)
                    }
                }
                content(for: key)
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 12)
            .padding(.bottom, Metrics.sectionGap)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(navigator.showsStatsEnd ? .bottom : nil)
        .tabScreen()
        .refreshable { await model.load(key, from: services.listens, refresh: true) }
        .task(id: Trigger(key: key, revision: services.listens.localRevision, accounts: accounts, day: day, attempt: attempt)) {
            await model.load(key, from: services.listens)
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { day = Calendar.current.startOfDay(for: .now) }
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                title
                Spacer(minLength: 12)
                sourceMenu
            }
            VStack(alignment: .leading, spacing: 12) {
                title
                sourceMenu
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Replay").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text("Your listening, ranked.").font(.subheadline).foregroundStyle(Color.waveSecondary)
        }
    }

    private var sourceMenu: some View {
        Menu {
            Picker("Source", selection: Binding { source } set: { savedSource = try? JSONEncoder().encode($0) }) {
                ForEach(sources, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(source.title)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .waveFont(.label)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: Metrics.minTapTarget)
            .background(Color.waveControl, in: .capsule)
        }
        .accessibilityLabel("Source")
        .accessibilityValue(source.title)
    }

    private func note(for key: StatsModel.Key) -> String? {
        guard let snapshot = model.snapshots[key] else { return nil }
        if let savedAt = snapshot.savedAt {
            return "Can't reach \(source.title). Saved \(savedAt.formatted(date: .abbreviated, time: .shortened))."
        }
        return model.failures[key].map { "Couldn't update. \($0)" }
    }

    @ViewBuilder
    private func content(for key: StatsModel.Key) -> some View {
        if let snapshot = model.snapshots[key] {
            if snapshot.stats.total.plays == 0 {
                empty
            } else {
                StatsContent(snapshot: snapshot)
            }
        } else if let failure = model.failures[key] {
            ContentUnavailableView {
                Label("Couldn't Load Your Stats", systemImage: "wifi.exclamationmark")
            } description: {
                Text(failure)
            } actions: {
                Button("Try Again") { attempt += 1 }.secondaryAction()
            }
            .waveCard()
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Nothing Played Yet", systemImage: "music.note")
        } description: {
            Text(source == .local ? "Songs you play on this device show up here." : "\(source.title) has no plays for this time.")
        } actions: {
            Button("Go to Home") { navigator.tab = .home }.prominentAction()
        }
        .waveCard()
    }
}

private struct StatsContent: View {
    let snapshot: StatsModel.Snapshot

    var body: some View {
        let stats = snapshot.stats
        // The page wears the colours of the most played song.
        CoverColors(url: stats.top[.songs]?.first?.artworkURL) { tint in
            // Lazy, so that each card grows when it comes into view.
            LazyVStack(alignment: .leading, spacing: 12) {
                HeroCard(stats: stats, isComplete: snapshot.isComplete, poster: tint.poster)
                StatTiles {
                    StatTile(stats.total.plays.formatted(), label: "Plays")
                    StatTile(stats.songCount.formatted(), label: "Songs")
                    StatTile(stats.artistCount.formatted(), label: "Artists")
                    StatTile(stats.activeDays.formatted(), label: "Active Days")
                }
                TopSection(stats: stats, tint: tint.accent).padding(.vertical, Metrics.sectionGap - 12)
                if stats.range != .today { WrappedCard(stats: stats) }
                TimelineCard(stats: stats, tint: tint.accent)
                ClockCard(stats: stats, tint: tint.accent)
                ListeningHeatmapCard(stats: stats)
                SonicFingerprintCard(stats: stats)
                StreakGardenCard(stats: stats)
                StreakCard(stats: stats, tint: tint.accent)
                TimeMachineCard()
                RecordsSection(stats: stats)
            }
        }
    }
}
