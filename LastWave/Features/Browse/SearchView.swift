import SwiftUI

struct SearchView: View {
    @Environment(AppServices.self) private var services

    var body: some View { SearchScreen(model: SearchModel(catalog: services.catalog)) }
}

private struct SearchScreen: View {
    @State var model: SearchModel
    /// Whether the search field is in use, which tells typing from a query set by another screen.
    @State private var isEditing = false

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        content
            .navigationTitle("Search")
            .searchable(text: $navigator.searchQuery, isPresented: $isEditing, prompt: "Songs, Artists, Albums and More")
            .autocorrectionDisabled()
            .scrollDismissesKeyboard(.immediately)
            .onSubmit(of: .search) { run(navigator.searchQuery) }
            .onChange(of: navigator.searchQuery) { _, text in
                if isEditing { model.edit(text) } else { model.submit(text) }
            }
            .onAppear { model.submit(navigator.searchQuery) }
    }

    @ViewBuilder
    private var content: some View {
        let typed = navigator.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if let query = model.submitted {
            SearchResultsView(model: model, query: query)
        } else if typed.isEmpty {
            SearchLanding(run: run)
        } else {
            suggestions(typed)
        }
    }

    private func suggestions(_ typed: String) -> some View {
        List([typed] + model.suggestions.filter { $0 != typed }, id: \.self) { text in
            HStack(spacing: 12) {
                Button { run(text) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(text)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: Metrics.minTapTarget)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Button { navigator.searchQuery = text } label: {
                    Image(systemName: "arrow.up.backward")
                        .foregroundStyle(.secondary)
                        .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit “\(text)”")
                .padding(.trailing, -12)
            }
            .listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
        }
        .listStyle(.plain)
    }

    private func run(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        services.library.recordSearch(query)
        model.submit(query)
        navigator.searchQuery = query
    }
}

/// Recent searches and moods, before anything is typed.
private struct SearchLanding: View {
    let run: (String) -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let moods: [(name: String, symbol: String, color: Color)] = [
        ("Chill", "leaf.fill", .teal),
        ("Focus", "brain.head.profile", .indigo),
        ("Workout", "figure.run", .red),
        ("Party", "party.popper.fill", .cyan),
        ("Feel Good", "sun.max.fill", .orange),
        ("Sleep", "moon.stars.fill", .purple),
        ("Romance", "heart.fill", .pink),
        ("Commute", "tram.fill", .blue),
        ("Energy", "bolt.fill", .green),
        ("Sad", "cloud.rain.fill", .gray),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionGap) {
                let recent = services.library.recentSearches.prefix(8)
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        ShelfHeader(title: "Recently Searched", button: (title: "Clear", action: { services.library.clearRecentSearches() }))
                        VStack(spacing: 0) {
                            ForEach(recent, id: \.self) { query in
                                if query != recent.first { Divider().padding(.leading, Metrics.sectionGap) }
                                row(query)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    ShelfHeader(title: "Moods")
                    // Two columns on a phone, more where they fit, one for very large text.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 150), spacing: Metrics.gridGap)], spacing: Metrics.gridGap) {
                        ForEach(Self.moods, id: \.name) { mood in
                            Button { run("\(mood.name) Music") } label: { tile(mood.name, mood.symbol, mood.color) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 8)
            .padding(.bottom, Metrics.sectionGap)
        }
    }

    private func row(_ query: String) -> some View {
        Button { run(query) } label: {
            HStack(spacing: 12) {
                Image(systemName: "clock").foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                Text(query)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func tile(_ name: String, _ symbol: String, _ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            // Darkened so white text passes 4.5:1 on every system colour.
            .fill(color.mix(with: .black, by: 0.35).gradient)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                Image(systemName: symbol).font(.title2).padding(12).opacity(0.7).accessibilityHidden(true)
            }
            .overlay(alignment: .bottomLeading) {
                Text(name).font(.headline).lineLimit(1).padding(12)
            }
            .foregroundStyle(.white)
    }
}

private struct SearchResultsView: View {
    let model: SearchModel
    let query: String

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Group {
            if let found = model.results[model.scope] {
                let items = found.items(in: model.scope)
                if model.scope == .all, !found.isEmpty {
                    overview(found)
                } else if items.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    list(items)
                }
            } else if let failure = model.failure {
                ContentUnavailableView {
                    Label("Couldn't Load This", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure)
                } actions: {
                    Button("Try Again") { model.select(model.scope) }.buttonStyle(.bordered)
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pinnedTopBar(scopes)
    }

    private var scopes: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases) { scope in
                    let isSelected = scope == model.scope
                    Button { model.select(scope) } label: {
                        Text(scope.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isSelected ? Color(.systemBackground) : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemFill)), in: .capsule)
                            .frame(minHeight: Metrics.minTapTarget)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .safeAreaPadding(.horizontal, Metrics.margin)
    }

    private func overview(_ found: SearchResults) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.sectionGap) {
                if let top = found.topResult {
                    VStack(alignment: .leading, spacing: 12) {
                        ShelfHeader(title: "Top Result")
                        topResult(top)
                    }
                    .padding(.horizontal, Metrics.margin)
                }
                ForEach([SearchScope.songs, .albums, .artists, .playlists, .videos]) { scope in
                    let items = found.items(in: scope)
                    if !items.isEmpty {
                        ShelfView(
                            shelf: Shelf(id: scope.rawValue, title: scope.title, style: scope == .songs || scope == .videos ? .songs : .cards, items: items),
                            playsWholeShelf: false,
                            seeAll: { model.select(scope) }
                        )
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, Metrics.sectionGap)
        }
    }

    private func topResult(_ item: CatalogItem) -> some View {
        Button { open(item) } label: {
            HStack(spacing: Metrics.gridGap) {
                Artwork(url: item.artworkURL, side: 88, isCircle: item.isArtist)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(item.title).font(.title3.weight(.semibold)).lineLimit(2)
                        if item.isExplicit { ExplicitBadge() }
                    }
                    Text(item.labelledCaption).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: item.route == nil ? "play.fill" : "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .itemActions(item)
    }

    private func list(_ items: [CatalogItem]) -> some View {
        List(items) { item in
            ItemRow(item: item) { open(item) }
                .listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
                .alignmentGuide(.listRowSeparatorLeading) { _ in Metrics.rowArtwork + 12 }
        }
        .listStyle(.plain)
    }

    private func open(_ item: CatalogItem) {
        if case .track(let track) = item {
            services.player.play([track], startingAt: 0)
        } else if let route = item.route {
            navigator.open(route)
        }
    }
}

private extension SearchScope {
    var title: String { rawValue.capitalized }
}

private extension SearchResults {
    func items(in scope: SearchScope) -> [CatalogItem] {
        switch scope {
        case .all: []
        case .songs: tracks.map(CatalogItem.track)
        case .videos: videos.map(CatalogItem.track)
        case .albums: albums.map(CatalogItem.album)
        case .artists: artists.map(CatalogItem.artist)
        case .playlists: playlists.map(CatalogItem.playlist)
        }
    }
}

private extension View {
    @ViewBuilder
    func pinnedTopBar(_ bar: some View) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .top, spacing: 0) { bar }
        } else {
            safeAreaInset(edge: .top, spacing: 0) { bar.background(.bar) }
        }
    }
}
