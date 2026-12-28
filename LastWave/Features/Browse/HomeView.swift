import Observation
import SwiftUI

struct HomeView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    /// Nil until the first page is there.
    @State private var model: HomeModel?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.sectionGap) {
                Greeting()
                let seeds = InfiniteRadio.seeds(liked: services.library.liked, history: services.library.history, on: .now)
                if !seeds.isEmpty { InfiniteRadio(seeds: seeds).padding(.horizontal, Metrics.margin) }
                QuickAccess()
                HomePills()
                ContinueListening()
                TopArtistsRow()
                WrappedTeaser()
                AddonStrip()
                if let model { shelves(model) } else { loader }
            }
            .padding(.top, Metrics.gridGap)
            .padding(.bottom, Metrics.sectionGap)
            .readableWidth()
        }
        .refreshable { await model?.refresh() }
        // YouTube Music's page follows what was played, also elsewhere.
        .onChange(of: scenePhase) { if scenePhase == .active, model?.isOld == true { Task { await model?.refresh() } } }
        // Another account has another Home page.
        .onChange(of: services.accounts.account(for: .youTube)) { Task { await model?.refresh() } }
        .tabScreen()
        // Names the page for the back button's menu.
        .navigationTitle("Home")
    }

    private var loader: some View {
        let catalog = services.catalog
        return LoadingView {
            try await catalog.home(continuation: nil)
        } content: { page in
            Color.clear.onAppear { model = HomeModel(page: page, catalog: catalog) }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.detailArtwork)
    }

    @ViewBuilder
    private func shelves(_ model: HomeModel) -> some View {
        ForEach(model.shelves) { ShelfView(shelf: $0) }
        if let next = model.continuation {
            ZStack {
                if model.hasFailed {
                    Button("Try Again") { Task { await model.loadMore() } }.secondaryAction()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget)
            .task(id: next) { await model.loadMore() }
        } else if model.shelves.isEmpty {
            ContentUnavailableView("Nothing Here Yet", systemImage: "music.note.house", description: Text("Pull down to try again."))
        }
    }
}

private struct Greeting: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 12) {
                WaveMark()
                    .fill(.primary)
                    .aspectRatio(WaveMark.ratio, contentMode: .fit)
                    .frame(height: Metrics.minTapTarget)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.text(for: context.date))
                        .waveFont(.display)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.subheadline)
                        .foregroundStyle(Color.waveSecondary)
                }
                Spacer(minLength: 0)
                if services.hasProfile {
                    NavigationLink(value: Route.settings) { ProfilePicture(side: Metrics.minTapTarget) }
                        .buttonStyle(WaveCardStyle())
                        .accessibilityLabel("Settings")
                } else {
                    NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape.fill") }
                        .buttonStyle(WaveCircleStyle(isGlass: true))
                }
            }
        }
        .padding(Metrics.margin)
        .background(
            LinearGradient(colors: [Color.waveAccent.opacity(0.85), Color.waveAccent.opacity(0.35), Color.waveCard],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: .rect(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1) }
        .padding(.horizontal, Metrics.margin)
    }

    private static func text(for date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }
}

/// A station made of songs the listener knows and ones like them, on a poster in the colours of the first cover.
struct InfiniteRadio: View {
    let seeds: [Track]

    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isStarting = false
    @State private var starts = 0

    /// Up to three songs. The first is another liked song every day, or the last one played when nothing is liked.
    static func seeds(liked: [Track], history: [HistoryEntry], on date: Date) -> [Track] {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        let recent = Array(liked.prefix(20))
        let start = recent.isEmpty ? 0 : day % recent.count
        let known = Array(recent[start...]) + Array(recent[..<start]) + history.prefix(50).map(\.track)
        var seeds: [Track] = []
        // Two songs of one album would show the same cover twice.
        for track in known where seeds.count < 3 && !seeds.contains(where: { $0.id == track.id || $0.artworkURL == track.artworkURL }) {
            seeds.append(track)
        }
        return seeds
    }

    /// The first song, then its radio with the other songs woven in.
    static func station(seeds: [Track], radio: [Track]) -> [Track] {
        var station = radio.filter { track in !seeds.contains { $0.id == track.id } }
        for (index, seed) in seeds.dropFirst().enumerated() { station.insert(seed, at: min(station.count, 3 + index * 4)) }
        return Array(seeds.prefix(1)) + station
    }

    var body: some View {
        CoverColors(url: seeds.first?.artworkURL) { tint in
            Button(action: play) {
                Group {
                    if sizeClass == .regular, !typeSize.isAccessibilitySize {
                        HStack(spacing: Metrics.sectionGap) {
                            words
                            fan
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 18) {
                            if !typeSize.isAccessibilitySize { fan.frame(maxWidth: .infinity) }
                            words
                        }
                    }
                }
                .padding(Metrics.margin)
                .posterCard(tint.poster, isMoving: services.player.isPlaying)
            }
            .buttonStyle(WaveCardStyle())
        }
        .disabled(isStarting)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Play Infinite Radio")
        .accessibilityValue(startsWith)
        .accessibilityAction { play() }
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
    }

    private var startsWith: String { "Starts with \(seeds.first?.title ?? "")" }

    private var fan: some View { CoverFan(tracks: seeds) }

    private var words: some View {
        HStack(spacing: Metrics.gridGap) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Infinite Radio").waveFont(.display).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.7)
                Text(startsWith).font(.subheadline).foregroundStyle(.primary.opacity(0.8)).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            }
            .foregroundStyle(Color.primary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "play.fill")
                .font(.system(size: 22, weight: .bold))
                .opacity(isStarting ? 0 : 1)
                .overlay { if isStarting { ProgressView().tint(Color.waveOnAccent) } }
                .foregroundStyle(Color.waveOnAccent)
                .frame(width: 58, height: 58)
                .background(Color.waveAccent, in: .circle)
        }
    }

    private func play() {
        guard !isStarting, let first = seeds.first else { return }
        isStarting = true
        starts += 1
        Task {
            // Without an answer the known songs still play, and autoplay may carry on from them.
            let radio = (try? await services.catalog.radio(for: first)) ?? []
            services.player.play(Self.station(seeds: seeds, radio: radio), shuffled: false)
            isStarting = false
        }
    }
}

private struct QuickAccess: View {
    @Environment(AppServices.self) private var services
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 132

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Quick Access").padding(.horizontal, Metrics.margin)
            if sizeClass == .regular {
                tiles(width: nil).padding(.horizontal, Metrics.margin)
            } else {
                ScrollView(.horizontal) { tiles(width: width) }
                    .scrollIndicators(.hidden)
                    .safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }

    private func tiles(width: CGFloat?) -> some View {
        let library = services.library
        let downloaded = services.downloads.items.count(where: { DownloadProgress.isDone($0.state) })
        return HStack(spacing: 12) {
            tile("Liked Songs", "heart.fill", .pink, SongTotals.count(library.liked.count), .likedSongs, width)
            tile("Downloads", "arrow.down", .teal, SongTotals.count(downloaded), .downloads, width)
            tile("History", "clock.fill", .indigo, library.history.count == 1 ? "1 play" : "\(library.history.count.formatted()) plays", .history, width)
            tile("Albums", "square.stack.fill", .orange, "\(library.savedAlbums.count.formatted()) saved", .savedAlbums, width)
        }
    }

    private func tile(_ title: String, _ symbol: String, _ color: Color, _ detail: String, _ route: Route, _ width: CGFloat?) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 10) {
                QuietField(color: color)
                    .frame(height: 76)
                    .overlay { Image(systemName: symbol).font(.title2.weight(.semibold)).accessibilityHidden(true) }
                    .clipShape(.rect(cornerRadius: Metrics.cardRadius - 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.footnote).foregroundStyle(Color.waveSecondary)
                }
                .lineLimit(1)
                .padding([.horizontal, .bottom], 4)
            }
            .waveCard(padding: 10)
        }
        .buttonStyle(.plain)
        .frame(width: width)
    }
}

/// A system colour made calm enough to carry primary text in both appearances.
struct QuietField: View {
    let color: Color

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let (near, far) = scheme == .dark
            ? (color.blended(with: .black, by: 0.45), color.blended(with: .black, by: 0.65))
            : (color.blended(with: .white, by: 0.75), color.blended(with: .white, by: 0.55))
        LinearGradient(colors: [near, far], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

@MainActor
@Observable
final class HomeModel {
    private(set) var shelves: [Shelf] = []
    /// Token of the next page; nil at the end.
    private(set) var continuation: String?
    private(set) var hasFailed = false

    var isOld: Bool { loadedAt.timeIntervalSinceNow < -30 * 60 }

    @ObservationIgnored private var loadedAt = Date.now
    @ObservationIgnored private let catalog: any MusicCatalog
    @ObservationIgnored private var usedTokens: Set<String> = []

    init(page: HomePage, catalog: any MusicCatalog) {
        self.catalog = catalog
        add(page)
    }

    func loadMore() async {
        guard let token = continuation else { return }
        hasFailed = false
        do {
            let page = try await catalog.home(continuation: token)
            // Pulling to refresh may have started the list over meanwhile.
            if continuation == token { add(page) }
        } catch {
            if !Task.isCancelled, continuation == token { hasFailed = true }
        }
    }

    /// Keeps what is on screen when it fails.
    func refresh() async {
        guard let page = try? await catalog.home(continuation: nil) else { return }
        loadedAt = .now
        shelves = []
        usedTokens = []
        hasFailed = false
        add(page)
    }

    private func add(_ page: HomePage) {
        var seen = Set(shelves.map(\.id))
        shelves += page.shelves.filter { !$0.items.isEmpty && seen.insert($0.id).inserted }
        // A token seen before would load the same pages forever.
        continuation = page.continuation.flatMap { usedTokens.insert($0).inserted ? $0 : nil }
    }
}

// MARK: - Home 1.5 sections

private struct HomePills: View {
    @Environment(Navigator.self) private var navigator
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                pill("Liked", "heart.fill", .likedSongs)
                pill("Downloads", "arrow.down.circle.fill", .downloads)
                pill("Addons", "puzzlepiece.extension.fill", .addons)
                Button { navigator.tab = .stats } label: { Label("Wrapped", systemImage: "sparkles") }
                    .buttonStyle(ChipStyle(isOn: true))
                pill("History", "clock.fill", .history)
            }
        }
        .scrollIndicators(.hidden)
        .safeAreaPadding(.horizontal, Metrics.margin)
    }
    private func pill(_ title: String, _ symbol: String, _ route: Route) -> some View {
        NavigationLink(value: route) { Label(title, systemImage: symbol) }.buttonStyle(ChipStyle())
    }
}

private struct ContinueListening: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        let tracks = Array(Dictionary(grouping: services.library.history, by: { $0.track.id }).values
            .compactMap { $0.max(by: { $0.playedAt < $1.playedAt })?.track }
            .sorted { a, b in
                (services.library.history.first { $0.track.id == a.id }?.playedAt ?? .distantPast) >
                (services.library.history.first { $0.track.id == b.id }?.playedAt ?? .distantPast)
            }.prefix(12))
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Continue Listening").padding(.horizontal, Metrics.margin)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            Button { services.player.play(tracks, startingAt: index) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Artwork(url: track.artworkURL, side: 132, track: track)
                                        .overlay(alignment: .bottomTrailing) {
                                            Image(systemName: "play.fill").font(.caption.weight(.bold))
                                                .foregroundStyle(Color.waveOnAccent)
                                                .frame(width: 34, height: 34)
                                                .background(Color.waveAccent, in: .circle).padding(8)
                                        }
                                    Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(track.artistLine).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                                }.frame(width: 132)
                            }.buttonStyle(WaveCardStyle())
                        }
                    }
                }.scrollIndicators(.hidden).safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }
}

private struct TopArtistsRow: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        let artists = Array(services.library.savedArtists.prefix(12))
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Your Artists").padding(.horizontal, Metrics.margin)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(artists) { artist in
                            NavigationLink(value: Route.artist(artist)) {
                                VStack(spacing: 8) {
                                    Artwork(url: artist.artworkURL, side: 76, isCircle: true)
                                        .overlay { Circle().strokeBorder(Color.waveAccent.opacity(0.5), lineWidth: 2) }
                                    Text(artist.name).font(.footnote.weight(.medium)).lineLimit(1).frame(width: 84)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }.scrollIndicators(.hidden).safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }
}

private struct WrappedTeaser: View {
    @Environment(Navigator.self) private var navigator
    var body: some View {
        Button { navigator.tab = .stats } label: {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.title2.weight(.bold))
                    .foregroundStyle(Color.waveOnAccent)
                    .frame(width: 52, height: 52).background(.white.opacity(0.22), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your Wrapped is ready").font(.headline)
                    Text("Top songs, minutes, persona — with music.").font(.subheadline).opacity(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.headline.weight(.bold))
            }
            .foregroundStyle(Color.waveOnAccent)
            .padding(Metrics.margin)
            .background(LinearGradient(colors: [Color.waveAccent, Color.waveAccent.opacity(0.55)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: .rect(cornerRadius: 24, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1) }
        }
        .buttonStyle(WaveCardStyle())
        .padding(.horizontal, Metrics.margin)
    }
}

private struct AddonStrip: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        let enabled = services.addons.addons.filter(\.isEnabled)
        let healthy = enabled.filter { if case .ok = services.addons.health(of: $0.id) { true } else { false } }.count
        NavigationLink(value: Route.addons) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.headline.weight(.bold)).foregroundStyle(Color.waveAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(enabled.isEmpty ? "No addons enabled" : "\(enabled.count) addon\(enabled.count == 1 ? "" : "s") enabled")
                        .font(.subheadline.weight(.semibold))
                    Text(enabled.isEmpty ? "Add one for Hi-Res FLAC playback" : "\(healthy) healthy · tap for Addon Health")
                        .font(.footnote).foregroundStyle(Color.waveSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Color.waveSecondary)
            }.waveCard(padding: 14)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Metrics.margin)
    }
}
