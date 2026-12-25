import SwiftUI

struct PodcastsView: View {
    @Environment(AppServices.self) private var services
    @State private var query = ""
    @State private var results: PodcastShelf?
    @State private var problem: String?

    private var words: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        WaveScrollPage {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                TextField("Shows and episodes", text: $query).autocorrectionDisabled().submitLabel(.search)
                if !words.isEmpty, results == nil, problem == nil { ProgressView() }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .connectedRow(index: 0, count: 1)
            if let problem { ProblemLabel(problem) }
            if words.isEmpty { landing } else if let results { found(results) }
        }
        .navigationTitle("Podcasts")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: words) { await search() }
    }

    @ViewBuilder
    private var landing: some View {
        let store = services.podcastStore
        let started = store.unfinished.prefix(5).map { PodcastEpisode(track: $0.track) }
        if !started.isEmpty { EpisodeGroup(title: "Continue Listening", episodes: Array(started), playsOn: false) }
        if !store.followed.isEmpty { ShowShelf(title: "Following", shows: store.followed) }
        let catalog = services.podcasts
        LoadingView {
            try await catalog.podcastShelves()
        } content: { shelves in
            VStack(alignment: .leading, spacing: Metrics.sectionGap) {
                ForEach(shelves) { shelf in
                    if !shelf.shows.isEmpty { ShowShelf(title: shelf.title, shows: shelf.shows) }
                    if !shelf.episodes.isEmpty { EpisodeGroup(title: shelf.title, episodes: shelf.episodes) }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.detailArtwork)
    }

    @ViewBuilder
    private func found(_ shelf: PodcastShelf) -> some View {
        if shelf.shows.isEmpty, shelf.episodes.isEmpty { ContentUnavailableView.search(text: words) }
        if !shelf.shows.isEmpty { ShowShelf(title: "Shows", shows: shelf.shows) }
        if !shelf.episodes.isEmpty { EpisodeGroup(title: "Episodes", episodes: shelf.episodes, playsOn: false) }
    }

    private func search() async {
        results = nil
        problem = nil
        guard !words.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let found = try await services.podcasts.searchPodcasts(words)
            if !Task.isCancelled { results = found }
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

struct PodcastView: View {
    let show: PodcastShow

    @Environment(AppServices.self) private var services

    var body: some View {
        let catalog = services.podcasts
        LoadingView { [show] in
            try await catalog.podcast(show)
        } content: { page in
            PodcastContent(page: page)
        }
        .wavePage()
        .navigationTitle(show.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PodcastContent: View {
    let page: PodcastPage

    @Environment(AppServices.self) private var services
    @State private var older: [PodcastEpisode] = []
    @State private var continuation: String?
    @State private var hasFailed = false

    init(page: PodcastPage) {
        self.page = page
        _continuation = State(initialValue: page.episodes.continuation)
    }

    var body: some View {
        let store = services.podcastStore
        let isFollowed = store.isFollowed(page.show)
        WaveScrollPage {
            HStack(spacing: Metrics.gridGap) {
                Artwork(url: page.show.artworkURL, side: 120)
                VStack(alignment: .leading, spacing: 6) {
                    Text(page.show.title).waveFont(.title).lineLimit(3).accessibilityAddTraits(.isHeader)
                    if let publisher = page.show.publisher { Text(publisher).font(.subheadline).foregroundStyle(Color.waveSecondary) }
                }
            }
            Button(isFollowed ? "Following" : "Follow", systemImage: isFollowed ? "checkmark" : "plus") {
                store.setFollowed(page.show, !isFollowed)
            }
            .buttonStyle(WavePillStyle(isProminent: !isFollowed, fillsWidth: true))
            .sensoryFeedback(.selection, trigger: isFollowed)
            if let about = page.about, !about.isEmpty { ExpandableText(text: about) }
            EpisodeGroup(title: "Episodes", episodes: page.episodes.episodes + older)
            if let continuation {
                Group {
                    if hasFailed {
                        Button("Try Again") { hasFailed = false }.secondaryAction()
                    } else {
                        ProgressView().task(id: continuation) { await loadMore(continuation) }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget)
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.bounds(of: .scrollView)?.intersects(CGRect(origin: .zero, size: proxy.size)) ?? true
                } action: { isLoadingVisible = $0 }
            }
        }
    }

    @State private var isLoadingVisible = false

    private func loadMore(_ token: String) async {
        // The page is one tall stack, so the spinner exists long before anybody scrolls to it.
        while !isLoadingVisible {
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        }
        do {
            let more = try await services.podcasts.episodes(of: page.show, continuation: token)
            guard !Task.isCancelled else { return }
            let known = Set((page.episodes.episodes + older).map(\.id))
            older += more.episodes.filter { !known.contains($0.id) }
            continuation = more.continuation
        } catch {
            if !Task.isCancelled { hasFailed = true }
        }
    }
}

private struct ShowShelf: View {
    let title: String
    let shows: [PodcastShow]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle(title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.gridGap) {
                    ForEach(shows) { show in
                        NavigationLink(value: Route.podcast(show)) {
                            VStack(alignment: .leading, spacing: 4) {
                                Artwork(url: show.artworkURL, side: Metrics.cardArtwork).padding(.bottom, 4)
                                Text(show.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                if let publisher = show.publisher {
                                    Text(publisher).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                                }
                            }
                            .multilineTextAlignment(.leading)
                            .frame(width: Metrics.cardArtwork, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .safeAreaPadding(.horizontal, Metrics.margin)
            .padding(.horizontal, -Metrics.margin)
        }
    }
}

private struct EpisodeGroup: View {
    let title: String
    let episodes: [PodcastEpisode]
    /// Goes on with the episodes below; not for lists of things that only look alike.
    var playsOn = true

    @Environment(AppServices.self) private var services

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle(title)
            LazyVStack(spacing: Metrics.connectedGap) {
                ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                    EpisodeRow(episode: episode) { play(index) }.connectedRow(index: index, count: episodes.count)
                }
            }
        }
    }

    private func play(_ index: Int) {
        let player = services.player
        if player.current?.id == episodes[index].id { return player.togglePlayPause() }
        // Shuffled episodes make no sense.
        player.setShuffled(false)
        player.play(playsOn ? episodes[index...].map(\.track) : [episodes[index].track], startingAt: 0)
    }
}

private struct EpisodeRow: View {
    let episode: PodcastEpisode
    let action: () -> Void

    @Environment(AppServices.self) private var services

    private var isCurrent: Bool { services.player.current?.id == episode.id }

    var body: some View {
        let progress = services.podcastStore.progress[episode.id]
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    Artwork(url: episode.track.artworkURL, side: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.track.title).font(.body.weight(isCurrent ? .bold : .medium)).lineLimit(2)
                        Text(details(progress)).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                        if let progress, !progress.isFinished {
                            ProgressView(value: progress.fraction).tint(Color.waveAccent).accessibilityLabel("Heard")
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if isCurrent { PlayingIndicator() }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            Menu { TrackMenu(track: episode.track) } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.waveSecondary)
                    .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More options for \(episode.track.title)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 10)
    }

    private func details(_ progress: EpisodeProgress?) -> String {
        let length: String? = if let progress, progress.isFinished {
            "Finished"
        } else if let progress {
            Self.minutes(progress.duration - progress.position) + " left"
        } else {
            episode.track.duration.map(Self.minutes)
        }
        return [episode.published ?? episode.track.podcast?.title, length].compactMap(\.self).joined(separator: " • ")
    }

    private static func minutes(_ time: TimeInterval) -> String {
        Duration.seconds(max(60, time)).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }
}
