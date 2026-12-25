import Observation
import SwiftUI

struct HomeView: View {
    @Environment(AppServices.self) private var services
    /// Nil until the first page is there.
    @State private var model: HomeModel?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.sectionGap) {
                Greeting()
                if let seed = InfiniteRadio.seed(liked: services.library.liked, history: services.library.history, on: .now) {
                    InfiniteRadio(seed: seed).padding(.horizontal, Metrics.margin)
                }
                QuickAccess()
                if let model { shelves(model) } else { loader }
            }
            .padding(.top, Metrics.gridGap)
            .padding(.bottom, Metrics.sectionGap)
            .readableWidth()
        }
        .refreshable { await model?.refresh() }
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
            HStack(alignment: .top, spacing: 8) {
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
                NavigationLink(value: Route.jam) { Label("Jam", systemImage: "person.2.wave.2.fill") }
                    .buttonStyle(WaveCircleStyle(isProminent: services.jam.room != nil))
                NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape.fill") }
                    .buttonStyle(WaveCircleStyle())
            }
        }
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

/// A station that starts from a song the listener knows, over the colours of its cover.
struct InfiniteRadio: View {
    let seed: Track

    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isStarting = false
    @State private var starts = 0

    /// Another liked song every day, or the last one played when nothing is liked.
    static func seed(liked: [Track], history: [HistoryEntry], on date: Date) -> Track? {
        guard !liked.isEmpty else { return history.first?.track }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        return liked[day % min(liked.count, 20)]
    }

    var body: some View {
        CoverColors(url: seed.artworkURL) { tint in
            HStack(spacing: Metrics.gridGap) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Made for You", systemImage: "sparkles")
                        .waveFont(.label)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.1), in: .capsule)
                    Text("Infinite Radio").waveFont(.title).accessibilityAddTraits(.isHeader)
                    Text("Starts with \(seed.title)").font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(2)
                    Spacer(minLength: 0)
                    Button(action: play) {
                        Label("Play", systemImage: "play.fill")
                            .opacity(isStarting ? 0 : 1)
                            .overlay { if isStarting { ProgressView().tint(Color.waveOnAccent) } }
                    }
                    .prominentAction()
                    .disabled(isStarting)
                }
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize { Artwork(url: seed.artworkURL, side: 112) }
            }
            .padding(Metrics.margin)
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .leading)
            .background(
                LinearGradient(colors: tint.field, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous)
            )
        }
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
    }

    private func play() {
        isStarting = true
        starts += 1
        Task {
            // Without an answer the song still plays, and autoplay may carry on from it.
            let radio = (try? await services.catalog.radio(for: seed)) ?? []
            services.player.play([seed] + radio, shuffled: false)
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
