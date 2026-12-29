import Observation
import SwiftUI

struct HomeView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    /// Nil until the first page is there.
    @State private var model: HomeModel?
    @State private var seeAllShelf: Shelf?
    @State private var loadFailed = false
    @State private var loadAttempt = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                HomeHeader()
                ForEach(visibleSections) { section in
                    sectionView(section)
                }
                if let model {
                    continuation(model)
                } else {
                    loader
                }
            }
            .padding(.top, 8)
            .padding(.bottom, Metrics.sectionGap)
            .readableWidth()
        }
        // Hero lives outside the scroll content so it can run to the
        // physical top edge, under the status bar, instead of starting
        // below the safe area where the content begins.
        .background(alignment: .top) {
            HomeHeroBackdrop(url: heroArtworkURL)
                .ignoresSafeArea(.container, edges: [.top, .horizontal])
        }
        .refreshable {
            // Pulling down must also retry a first load that never landed;
            // model is nil then, so refresh() alone was a no-op.
            if let model { await model.refresh() } else { loadAttempt += 1 }
        }
        .onChange(of: scenePhase) { if scenePhase == .active, model?.isOld == true { Task { await model?.refresh() } } }
        .onChange(of: services.accounts.account(for: .youTube)) {
            if let model { Task { await model.refresh() } } else { loadAttempt += 1 }
        }
        .tabScreen(coversTop: false)
        .navigationTitle("LastWave")
        .navigationDestination(item: $seeAllShelf) { ShelfDetailPage(shelf: $0) }
    }

    /// Content Preferences: the listener's order, minus hidden sections
    /// and the sections their hide switches turn off.
    private var visibleSections: [HomeSection] {
        let settings = services.settings
        let provider = settings.recommendationsProvider
        let spotifyConnected = services.accounts.account(for: .spotify).map { !$0.isExpired } ?? false
        let sections = settings.homeSectionOrder.filter { section in
            if settings.homeHiddenSections.contains(section) { return false }
            // Spotify chosen: YouTube Music recommendation shelves go away
            // entirely instead of sitting under the Spotify picks. New
            // Releases and Top Charts stay: they are discovery, not picks
            // for this listener. Auto with Spotify connected hides the
            // unlabelled editorial shelves and keeps Made For You below
            // as the fallback if Spotify gives nothing.
            if provider == .spotify, section == .madeForYou || section == .editorial { return false }
            if provider == .auto, spotifyConnected, section == .editorial { return false }
            return switch section {
            case .speedDial: settings.showSpeedDial
            case .categoryChips: !settings.hideCategoryChips
            case .recents: !settings.hideRecents
            case .topPicks: !settings.hideTopPicks
            case .findYourMood: !settings.hideFindYourMood
            default: true
            }
        }
        // Spotify picks lead the page when they are the chosen source.
        guard provider != .youTube, sections.contains(.spotify) else { return sections }
        return [.spotify] + sections.filter { $0 != .spotify }
    }

    @ViewBuilder
    private func sectionView(_ section: HomeSection) -> some View {
        switch section {
        case .speedDial: SpeedDial()
        case .categoryChips: CategoryChips()
        case .jumpBackIn: JumpBackIn()
        case .recents: RecentlyPlayed()
        case .spotify: SpotifyShelf()
        case .madeForYou: MadeForYou(shelves: categorized(.madeForYou), seeAll: { seeAllShelf = $0 })
        case .topPicks: TopPicks()
        case .findYourMood: FindYourMood()
        case .newReleases:
            if let model {
                ForEach(categorized(.newReleases, in: model)) { shelf in
                    ShelfView(shelf: shelf, seeAll: { seeAllShelf = shelf }, titleOverride: shelf.id == categorized(.newReleases, in: model).first?.id ? "New Releases" : nil)
                }
            }
        case .topCharts:
            if let model {
                ForEach(categorized(.topCharts, in: model)) { shelf in
                    TopChartsShelf(shelf: shelf) { seeAllShelf = shelf }
                }
            }
        case .wrapped: WrappedTeaser()
        case .topArtists: TopArtistsRow()
        case .editorial:
            if let model {
                ForEach(categorized(.editorial, in: model)) { shelf in
                    ShelfView(shelf: shelf, seeAll: { seeAllShelf = shelf })
                }
            }
        }
    }

    private var heroArtworkURL: URL? {
        services.player.current?.artworkURL
            ?? services.library.history.first?.track.artworkURL
            ?? services.library.liked.first?.artworkURL
            ?? services.library.savedAlbums.first?.artworkURL
    }

    private enum ShelfKind { case madeForYou, newReleases, topCharts, editorial }

    private func categorized(_ kind: ShelfKind) -> [Shelf] {
        guard let model else { return [] }
        return categorized(kind, in: model)
    }

    /// The catalogue's shelves, filed into Apple Music's Home sections.
    /// A shelf is never relabelled into a section its own title does not
    /// support: unmatched shelves stay editorial, under their own names.
    private func categorized(_ kind: ShelfKind, in model: HomeModel) -> [Shelf] {
        let shelves = services.settings.hideVideosFromHome
            ? model.shelves.compactMap { shelf -> Shelf? in
                var shelf = shelf
                shelf.items = shelf.items.filter { item in
                    if case .track(let track) = item { return !track.isVideo }
                    return true
                }
                return shelf.items.isEmpty ? nil : shelf
            }
            : model.shelves
        return shelves.filter { shelf in
            let text = (shelf.title + " " + (shelf.subtitle ?? "")).lowercased()
            let isChart = text.contains("chart") || text.contains("top songs") || text.contains("top 100") || text.contains("top tracks")
            let isNew = text.contains("new release") || text.contains("new music") || text.contains("latest release")
                || text.contains("new album") || text.contains("best new") || text.contains("new songs")
            let isMade = text.contains("for you") || text.contains("made for") || text.contains("mix")
                || text.contains("discover") || text.contains("personal") || text.contains("recommended")
                || text.contains("because you") || text.contains("your daily") || text.contains("stations for")
            return switch kind {
            case .topCharts: isChart
            case .newReleases: !isChart && isNew
            case .madeForYou: !isChart && !isNew && isMade
            case .editorial: !isChart && !isNew && !isMade
            }
        }
    }

    /// The catalogue shelves load under Made For You. A failure there
    /// (offline, a TLS handshake the network dropped) must not leave a
    /// full-screen error card under the local sections that did load:
    /// one quiet row with a retry, and pull-to-refresh retries too.
    private var loader: some View {
        Group {
            if loadFailed {
                HStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(Color.waveSecondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(services.settings.recommendationsProvider == .spotify ? "Charts unavailable" : "Recommendations unavailable").font(.subheadline.weight(.semibold))
                        Text("Your library above still works.").font(.footnote).foregroundStyle(Color.waveSecondary)
                    }
                    Spacer(minLength: 0)
                    Button("Try Again") { loadAttempt += 1 }.secondaryAction()
                }
                .padding(.horizontal, Metrics.margin)
                .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: Metrics.detailArtwork)
            }
        }
        .task(id: loadAttempt) {
            guard model == nil else { return }
            loadFailed = false
            let catalog = services.catalog
            do {
                let page = try await catalog.home(continuation: nil)
                if !Task.isCancelled { model = HomeModel(page: page, catalog: catalog) }
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
    }

    @ViewBuilder
    private func continuation(_ model: HomeModel) -> some View {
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

/// Apple Music's Home header: the large title, the listener's avatar at the
/// trailing edge, and the section rule underneath. Nothing else.
private struct HomeHeader: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                // The LastWave mark, back where it belongs: beside the title,
                // sized to balance the profile avatar opposite.
                WaveMark()
                    .fill(Color.waveOnAccent)
                    .frame(width: 25, height: 27)
                    .frame(width: 38, height: 38)
                    .background(Color.waveAccentGradient, in: .rect(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(.primary.opacity(0.10), lineWidth: 0.5)
                    }
                    .shadow(color: Color.waveAccent.opacity(0.35), radius: 8, y: 3)
                    .accessibilityHidden(true)
                Text("LastWave")
                    .font(.system(size: 34, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                NavigationLink(value: Route.settings) {
                    ProfilePicture(side: 36)
                        .overlay { Circle().strokeBorder(.primary.opacity(0.10), lineWidth: 0.5) }
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                }
                .buttonStyle(WaveCardStyle())
                .accessibilityLabel("Profile and Settings")
                // Long-press the avatar to switch theme from Home: one tap
                // per theme, applied instantly with the app-wide crossfade.
                .contextMenu {
                    Menu("Colour Theme") {
                        ForEach(WaveTheme.allCases) { theme in
                            Button {
                                withAnimation(.easeInOut(duration: 0.45)) { WaveTheme.apply(theme) }
                            } label: {
                                Label(theme.title, systemImage: theme == WaveTheme.current ? "checkmark" : theme.symbol)
                            }
                        }
                        Divider()
                        Button("Match App Icon") {
                            withAnimation(.easeInOut(duration: 0.45)) { WaveTheme.followIcon() }
                        }
                    }
                }
            }
            EditorialHairline()
        }
        .padding(.horizontal, Metrics.margin)
    }
}

/// The magic behind the header and Jump Back In: the current (or most
/// recent) cover's colours as a slow, breathing gradient that melts into
/// the page. Still under Reduce Motion, solid under Reduce Transparency,
/// and pale in light mode / deep in dark so the title always reads.
private struct HomeHeroBackdrop: View {
    let url: URL?

    @Environment(AppServices.self) private var services
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var drift = false

    var body: some View {
        CoverColors(url: url) { tint in
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [
                        (scheme == .dark ? tint.poster[0] : tint.field[0]).opacity(scheme == .dark ? 0.55 : 0.42),
                        (scheme == .dark ? tint.poster[1] : tint.field[1]).opacity(scheme == .dark ? 0.34 : 0.26),
                        Color.waveBackground.opacity(0),
                    ],
                    startPoint: drift ? .topTrailing : .topLeading,
                    endPoint: .bottom
                )
                if !reduceTransparency, !services.settings.reduceTransparency {
                    Circle()
                        .fill(Color.waveAccent.opacity(scheme == .dark ? 0.20 : 0.13))
                        .frame(width: 300, height: 300)
                        .blur(radius: 70)
                        .offset(x: drift ? 90 : -70, y: -150)
                    Circle()
                        .fill((scheme == .dark ? tint.poster[1] : tint.field[2]).opacity(0.35))
                        .frame(width: 240, height: 240)
                        .blur(radius: 60)
                        .offset(x: drift ? -110 : 80, y: -90)
                }
            }
            .frame(height: 640)
            .frame(maxWidth: .infinity)
            .clipped()
            .mask {
                LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
            }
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
        Button(action: play) {
            Group {
                if sizeClass == .regular, !typeSize.isAccessibilitySize {
                    HStack(spacing: Metrics.sectionGap) {
                        words
                        fan
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        if !typeSize.isAccessibilitySize { fan.frame(maxWidth: .infinity) }
                        words
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(radius: 16)
        }
        .buttonStyle(WaveCardStyle())
        .disabled(isStarting)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Play Infinite Radio")
        .accessibilityValue(startsWith)
        .accessibilityAction { play() }
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
    }

    private var startsWith: String { "Starts with \(seeds.first?.title ?? "")" }

    private var fan: some View { CoverFan(tracks: seeds, side: 104) }

    private var words: some View {
        HStack(spacing: Metrics.gridGap) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Infinite Radio").font(.title2.weight(.bold)).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.7)
                Text(startsWith).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            }
            .foregroundStyle(Color.primary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "play.fill")
                .font(.system(size: 18, weight: .bold))
                .opacity(isStarting ? 0 : 1)
                .overlay { if isStarting { ProgressView().tint(Color.waveOnAccent) } }
                .foregroundStyle(Color.waveOnAccent)
                .frame(width: 44, height: 44)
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

// MARK: - Apple Music Home sections

/// Unique recent songs, newest first.
private func recentTracks(_ history: [HistoryEntry], limit: Int) -> [Track] {
    var seen = Set<Track.ID>(); var tracks: [Track] = []
    for entry in history where seen.insert(entry.track.id).inserted {
        tracks.append(entry.track)
        if tracks.count == limit { break }
    }
    return tracks
}

private struct HomeSectionHeader: View {
    let title: String
    var seeAllRoute: Route?
    var body: some View {
        ShelfHeader(title: title, button: nil)
            .overlay(alignment: .topTrailing) {
                if let seeAllRoute {
                    NavigationLink(value: seeAllRoute) {
                        HStack(spacing: 3) {
                            Text("See All")
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                        }
                        .font(.subheadline).foregroundStyle(Color.waveAccent)
                        .frame(minHeight: Metrics.minTapTarget).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.vertical, -10)
                }
            }
            .padding(.horizontal, Metrics.margin)
    }
}

/// Jump Back In: Apple's large cards — recent songs, saved albums and
/// playlists at 272pt, artwork with a slow parallax as the shelf moves,
/// a glass play button, title and artist underneath.
private struct JumpBackIn: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass

    private enum Card: Identifiable {
        case track(Track, queue: [Track], index: Int)
        case album(AlbumSummary)
        case playlist(UserPlaylist)
        var id: String {
            switch self {
            case .track(let t, _, _): "track-\(t.id)"
            case .album(let a): "album-\(a.id)"
            case .playlist(let p): "playlist-\(p.id)"
            }
        }
        var title: String { switch self { case .track(let t,_,_): t.title; case .album(let a): a.title; case .playlist(let p): p.name } }
        var subtitle: String { switch self { case .track(let t,_,_): t.artistLine; case .album(let a): a.artists.map(\.name).formatted(.list(type: .and, width: .narrow)); case .playlist(let p): SongTotals.count(p.tracks.count) } }
        var artworkURL: URL? { switch self { case .track(let t,_,_): t.artworkURL; case .album(let a): a.artworkURL; case .playlist(let p): p.tracks.first?.artworkURL } }
        var track: Track? { if case .track(let t,_,_) = self { t } else { nil } }
    }

    var body: some View {
        let cards = makeCards()
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "Jump Back In", seeAllRoute: .history)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(cards) { card in cardView(card) }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }

    private func makeCards() -> [Card] {
        let recent = recentTracks(services.library.history, limit: 8).filter { !services.settings.hideVideosFromHome || !$0.isVideo }
        var cards: [Card] = recent.enumerated().map { .track($0.element, queue: recent, index: $0.offset) }
        // Albums and playlists woven in after the first two songs, as Apple
        // mixes kinds in this shelf rather than grouping them.
        let extras: [Card] = services.library.savedAlbums.prefix(4).map(Card.album)
            + services.library.playlists.prefix(4).map(Card.playlist)
        for (index, extra) in extras.enumerated() {
            cards.insert(extra, at: min(cards.count, 2 + index * 2))
        }
        if cards.isEmpty {
            let liked = Array(services.library.liked.prefix(8))
            cards = liked.enumerated().map { .track($0.element, queue: liked, index: $0.offset) }
        }
        return Array(cards.prefix(12))
    }

    private func cardView(_ card: Card) -> some View {
        let side: CGFloat = sizeClass == .regular ? 320 : 272
        return Button { open(card) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Artwork(url: card.artworkURL, side: side, track: card.track)
                    .scaleEffect(1.08)
                    .frame(width: side, height: side)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.waveOnAccent)
                            .frame(width: 40, height: 40)
                            .background(Color.waveAccent, in: .circle)
                            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                            .padding(10)
                    }
                    .shadow(color: .black.opacity(0.20), radius: 16, y: 8)
                    .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                        content.offset(x: phase.value * -14)
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title).font(.headline).lineLimit(1)
                    if !card.subtitle.isEmpty {
                        Text(card.subtitle).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                }
            }
            .frame(width: side, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(WaveCardStyle())
        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content.scaleEffect(phase.isIdentity ? 1 : 0.985).opacity(phase.isIdentity ? 1 : 0.92)
        }
    }

    private func open(_ card: Card) {
        switch card {
        case .track(_, let queue, let index): services.player.play(queue, startingAt: index)
        case .album(let album): navigator.open(.album(album))
        case .playlist(let playlist): navigator.open(.userPlaylist(playlist.id))
        }
    }
}

/// Recently Played: the standard 160pt editorial cards.
private struct RecentlyPlayed: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        let tracks = recentTracks(services.library.history, limit: 16).filter { !services.settings.hideVideosFromHome || !$0.isVideo }
        if tracks.count > 2 {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "Recently Played", seeAllRoute: .history)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            Button { services.player.play(tracks, startingAt: index) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Artwork(url: track.artworkURL, side: Metrics.cardArtwork, track: track)
                                        .editorialCorners()
                                        .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(track.artistLine).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                                    }
                                }.frame(width: Metrics.cardArtwork, alignment: .leading)
                            }
                            .buttonStyle(WaveCardStyle())
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content.scaleEffect(phase.isIdentity ? 1 : 0.97).opacity(phase.isIdentity ? 1 : 0.9)
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }
}

/// Made For You: Infinite Radio as the personal station, then any
/// personalised shelves the catalogue sent, under one Apple header.
private struct MadeForYou: View {
    let shelves: [Shelf]
    let seeAll: (Shelf) -> Void
    @Environment(AppServices.self) private var services

    var body: some View {
        let seeds = InfiniteRadio.seeds(liked: services.library.liked, history: services.library.history, on: .now)
        if !seeds.isEmpty || !shelves.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                HomeSectionHeader(title: "Made For You")
                if !seeds.isEmpty { InfiniteRadio(seeds: seeds).padding(.horizontal, Metrics.margin) }
                ForEach(shelves) { shelf in
                    ShelfView(shelf: shelf, seeAll: { seeAll(shelf) }, showsHeader: false)
                }
            }
        }
    }
}

/// Top Charts: ranked rows in sideways columns, rank in the accent,
/// the way Apple lays its charts out.
private struct TopChartsShelf: View {
    let shelf: Shelf
    let seeAll: () -> Void
    @Environment(AppServices.self) private var services

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: "Top Charts", subtitle: shelf.subtitle, button: (title: "See All", action: seeAll))
                .padding(.horizontal, Metrics.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 20) {
                    ForEach(Array(stride(from: 0, to: min(shelf.items.count, 20), by: 4)), id: \.self) { start in
                        VStack(spacing: 0) {
                            ForEach(Array(shelf.items[start..<min(start + 4, shelf.items.count)].enumerated()), id: \.element.id) { offset, item in
                                chartRow(rank: start + offset + 1, item: item)
                                    .hairlineBelow(inset: 92, isVisible: offset < 3 && start + offset + 1 < shelf.items.count)
                            }
                        }
                        .containerRelativeFrame(.horizontal) { length, _ in
                            let width = length + 2 * Metrics.margin
                            return width * 0.88 / max(1, (width / 360).rounded(.down))
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .safeAreaPadding(.horizontal, Metrics.margin)
        }
    }

    private func chartRow(rank: Int, item: CatalogItem) -> some View {
        Button { play(item) } label: {
            HStack(spacing: 12) {
                Text("\(rank)")
                    .font(.title3.weight(.bold)).foregroundStyle(Color.waveAccent)
                    .frame(width: 28, alignment: .center)
                Artwork(url: item.artworkURL, side: Metrics.rowArtwork, isCircle: item.isArtist, track: item.track)
                    .editorialCorners(6)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(item.title).font(.body).lineLimit(1)
                        if item.isExplicit { ExplicitBadge() }
                    }
                    if let caption = item.caption(), !caption.isEmpty {
                        Text(caption).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 60)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .itemActions(item)
    }

    private func play(_ item: CatalogItem) {
        guard case .track(let track) = item else { return }
        let tracks = shelf.items.compactMap { if case .track(let t) = $0 { t } else { nil } }
        services.player.play(tracks, startingAt: tracks.firstIndex(of: track) ?? 0)
    }
}

/// The See All page behind every editorial shelf.
private struct ShelfDetailPage: View {
    let shelf: Shelf
    @Environment(AppServices.self) private var services
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    if let subtitle = shelf.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(Color.waveSecondary)
                    }
                    Text(shelf.title).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                    EditorialHairline().padding(.top, 8)
                }
                if shelf.style == .songs {
                    VStack(spacing: 0) {
                        ForEach(Array(shelf.items.enumerated()), id: \.element.id) { index, item in
                            ItemRow(item: item) { play(item) }
                                .hairlineBelow(inset: 72, isVisible: index < shelf.items.count - 1)
                        }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: sizeClass == .regular ? 4 : 2), spacing: 20) {
                        ForEach(shelf.items) { item in
                            ItemCard(item: item, side: sizeClass == .regular ? 200 : 160) { play(item) }
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 8)
            .padding(.bottom, Metrics.sectionGap)
            .readableWidth()
        }
        .tabScreen()
        .navigationTitle(shelf.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func play(_ item: CatalogItem) {
        guard case .track(let track) = item else { return }
        let tracks = shelf.items.compactMap { if case .track(let t) = $0 { t } else { nil } }
        services.player.play(tracks, startingAt: tracks.firstIndex(of: track) ?? 0)
    }
}

private struct TopArtistsRow: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        let artists = Array(services.library.savedArtists.prefix(12))
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "Artists You Love", seeAllRoute: .savedArtists)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 16) {
                        ForEach(artists) { artist in
                            NavigationLink(value: Route.artist(artist)) {
                                VStack(spacing: 6) {
                                    Artwork(url: artist.artworkURL, side: 100, isCircle: true)
                                        .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
                                    Text(artist.name).font(.footnote).lineLimit(1).frame(width: 104)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }
}

private struct WrappedTeaser: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Recent covers for the poster stack; liked songs fill any gaps.
    private var covers: [Track] {
        var seen = Set<Track.ID>()
        var tracks: [Track] = []
        for track in services.library.history.map(\.track) + services.library.liked {
            if seen.insert(track.id).inserted { tracks.append(track) }
            if tracks.count == 3 { break }
        }
        return tracks
    }

    var body: some View {
        NavigationLink(value: Route.stats) {
            ZStack(alignment: .bottomLeading) {
                posterBackground
                HStack(alignment: .bottom, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("LASTWAVE WRAPPED", systemImage: "sparkles")
                            .font(.caption.weight(.black)).tracking(1.2)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.black.opacity(0.5), in: .capsule)
                        Text("Your Wrapped is ready")
                            .font(.system(size: 30, weight: .black, design: .rounded))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Top songs, minutes, persona — with music.")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        Label("Play Wrapped", systemImage: "play.fill")
                            .font(.subheadline.weight(.black))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(.white, in: .capsule)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    if !covers.isEmpty {
                        ZStack {
                            ForEach(Array(covers.enumerated()), id: \.element.id) { i, track in
                                Artwork(url: track.artworkURL, side: 68, track: track)
                                    .rotationEffect(.degrees(Double(i - 1) * 10))
                                    .offset(x: CGFloat(i) * 18 - 18, y: CGFloat(i % 2) * 12 - 6)
                                    .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
                            }
                        }
                        .frame(width: 104, height: 96)
                    }
                }
                .foregroundStyle(.white)
                .padding(20)
            }
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .shadow(color: Color.waveAccent.opacity(0.35), radius: 20, y: 10)
            .contentShape(.rect)
        }
        .buttonStyle(WaveCardStyle())
        .padding(.horizontal, Metrics.margin)
        .accessibilityLabel("Your Wrapped is ready. Play Wrapped")
    }

    /// Vivid Wrapped gradient with a slow breathing glow.
    private var posterBackground: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 20.0)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.85, green: 0.10, blue: 0.45),
                            Color.waveAccent,
                            Color(red: 0.12, green: 0.04, blue: 0.32),
                        ]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: size.width, y: size.height)
                    )
                )
                let glowX = size.width * (0.78 + 0.08 * sin(t * 0.4))
                context.fill(
                    Path(ellipseIn: CGRect(x: glowX - 110, y: -110, width: 220, height: 220)),
                    with: .color(.white.opacity(0.18))
                )
                for i in 0..<6 {
                    let x = size.width * (0.35 + Double(i) * 0.13)
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: -20))
                    path.addLine(to: CGPoint(x: x - size.height * 0.5, y: size.height + 20))
                    context.stroke(path, with: .color(.white.opacity(0.07)), lineWidth: 14)
                }
            }
        }
    }
}

/// Speed Dial: one-tap shortcuts to the places Home listeners jump to.
private struct SpeedDial: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    private var shortcuts: [(String, String, Route)] {
        [
            ("Liked Songs", "heart.fill", .likedSongs),
            ("Downloads", "arrow.down.circle.fill", .downloads),
            ("Local Music", "folder.fill", .localMusic),
            ("History", "clock.fill", .history),
            ("Name a Song", "waveform", .recognition),
            ("Wrapped", "sparkles", .stats),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(title: "Speed Dial")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(shortcuts, id: \.0) { shortcut in
                    Button { navigator.open(shortcut.2) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: shortcut.1)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Color.waveAccent)
                                .accessibilityHidden(true)
                            Text(shortcut.0).font(.footnote.weight(.semibold)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassCard(radius: 14)
                }
            }
            .padding(.horizontal, Metrics.margin)
        }
    }
}

/// Category chips: genres that open Search, like the native Home chips.
private struct CategoryChips: View {
    @Environment(Navigator.self) private var navigator

    private static let categories = ["All", "Afrobeats", "Amapiano", "Hip-Hop", "R&B", "Pop", "Dance", "Gospel", "Reggae", "Rock", "Jazz", "Gengetone"]

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(Self.categories, id: \.self) { category in
                    Button(category) {
                        navigator.searchQuery = category == "All" ? "" : "\(category) music"
                        navigator.tab = .search
                    }
                    .buttonStyle(ChipStyle(isOn: category == "All"))
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .safeAreaPadding(.horizontal, Metrics.margin)
    }
}

/// Top Picks: the listener's own most-loved songs, front and centre.
private struct TopPicks: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let picks = Array((services.library.liked + recentTracks(services.library.history, limit: 16))
            .filter { !services.settings.hideVideosFromHome || !$0.isVideo }
            .reduce(into: [Track]()) { result, track in
                if !result.contains(where: { $0.id == track.id }) { result.append(track) }
            }
            .prefix(12))
        if picks.count > 2 {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "Top Picks", seeAllRoute: .likedSongs)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(picks.enumerated()), id: \.element.id) { index, track in
                            Button { services.player.play(picks, startingAt: index) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Artwork(url: track.artworkURL, side: Metrics.cardArtwork, track: track)
                                        .editorialCorners()
                                        .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(track.artistLine).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                                    }
                                }
                                .frame(width: Metrics.cardArtwork, alignment: .leading)
                            }
                            .buttonStyle(WaveCardStyle())
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }
}

/// Find Your Mood: mood tiles that open Search for that mood.
private struct FindYourMood: View {
    @Environment(Navigator.self) private var navigator

    private static let moods: [(String, String)] = [
        ("Chill", "leaf.fill"), ("Focus", "brain.head.profile"), ("Workout", "figure.run"),
        ("Party", "party.popper.fill"), ("Feel Good", "sun.max.fill"), ("Sleep", "moon.stars.fill"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(title: "Find Your Mood")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(Self.moods, id: \.0) { mood in
                    Button {
                        navigator.searchQuery = "\(mood.0) music"
                        navigator.tab = .search
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: mood.1)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Color.waveAccent)
                                .accessibilityHidden(true)
                            Text(mood.0).font(.footnote.weight(.semibold)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassCard(radius: 14)
                }
            }
            .padding(.horizontal, Metrics.margin)
        }
    }
}
