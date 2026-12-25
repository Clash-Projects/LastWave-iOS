import SwiftUI

struct SearchView: View {
    @Environment(AppServices.self) private var services

    var body: some View { SearchScreen(model: SearchModel(catalog: services.catalog)) }
}

private struct SearchScreen: View {
    @State var model: SearchModel
    /// The text this page put into the field, which tells typing from a query set by another screen.
    @State private var ownText: String?
    @FocusState private var isFocused: Bool

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Metrics.gridGap) {
                if !isFocused, navigator.searchQuery.isEmpty {
                    Text("Search").waveFont(.display).accessibilityAddTraits(.isHeader)
                }
                field
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, Metrics.gridGap)
            .padding(.bottom, 8)
            if model.submitted != nil { ScopeChips(model: model) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .readableWidth()
        .animation(.snappy, value: isFocused)
        .scrollDismissesKeyboard(.immediately)
        .tabScreen()
        .navigationTitle("Search")
        .onChange(of: navigator.searchQuery) { openForeignQuery() }
        .onAppear { openForeignQuery() }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").fontWeight(.semibold).foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
            TextField("Search", text: Binding { navigator.searchQuery } set: { enter($0) }, prompt: Text("Songs, artists, albums").foregroundStyle(Color.waveSecondary))
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { run(navigator.searchQuery) }
            if !navigator.searchQuery.isEmpty {
                Button {
                    enter("")
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.waveSecondary)
                        .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
                .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 52)
        .background(Color.waveControl, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { isFocused = true }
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
        let texts = [typed] + model.suggestions.filter { $0 != typed }
        return ScrollView {
            VStack(spacing: Metrics.connectedGap) {
                ForEach(Array(texts.enumerated()), id: \.element) { index, text in
                    HStack(spacing: 0) {
                        Button { run(text) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "magnifyingglass").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                                Text(text).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, Metrics.gridGap)
                            .padding(.vertical, 8)
                            .frame(minHeight: 52)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Button {
                            enter(text)
                            isFocused = true
                        } label: {
                            Image(systemName: "arrow.up.backward")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.waveSecondary)
                                .frame(width: 52, height: 52)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit “\(text)”")
                    }
                    .tintedRow(index: index, count: texts.count)
                }
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.vertical, 8)
        }
    }

    private func enter(_ text: String) {
        ownText = text
        navigator.searchQuery = text
        model.edit(text)
    }

    private func run(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isFocused = false
        ownText = query
        navigator.searchQuery = query
        services.library.recordSearch(query)
        model.submit(query)
    }

    private func openForeignQuery() {
        if navigator.searchQuery != ownText { model.submit(navigator.searchQuery) }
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
                    VStack(alignment: .leading, spacing: 8) {
                        ShelfHeader(title: "Recent", button: (title: "Clear", action: { services.library.clearRecentSearches() }))
                            .padding(.horizontal, Metrics.margin)
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(recent, id: \.self) { query in
                                    Button(query) { run(query) }.buttonStyle(ChipStyle())
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .safeAreaPadding(.horizontal, Metrics.margin)
                    }
                }
                HStack(spacing: 12) {
                    shortcut("Name a Song", symbol: "waveform.badge.magnifyingglass", to: .recognition)
                    shortcut("Podcasts", symbol: "mic.fill", to: .podcasts)
                }
                .padding(.horizontal, Metrics.margin)
                VStack(alignment: .leading, spacing: 12) {
                    WaveSectionTitle("Moods")
                    // Two columns on a phone, more where they fit, one for very large text.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 150), spacing: 12)], spacing: 12) {
                        ForEach(Self.moods, id: \.name) { mood in
                            Button { run("\(mood.name) music") } label: { tile(mood.name, mood.symbol, mood.color) }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }
            .padding(.top, Metrics.gridGap)
            .padding(.bottom, Metrics.sectionGap)
        }
    }

    private func shortcut(_ title: String, symbol: String, to route: Route) -> some View {
        NavigationLink(value: route) {
            Label(title, systemImage: symbol)
                .waveFont(.button)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .waveCard(padding: 16)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func tile(_ name: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading) {
            Image(systemName: symbol).font(.title2.weight(.semibold)).accessibilityHidden(true)
            Spacer(minLength: 12)
            Text(name).waveFont(.button)
        }
        .padding(Metrics.gridGap)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .background { QuietField(color: color) }
        .clipShape(.rect(cornerRadius: Metrics.groupRadius, style: .continuous))
    }
}

private struct ScopeChips: View {
    let model: SearchModel

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases) { scope in
                    let isSelected = scope == model.scope
                    Button(scope.title) { model.select(scope) }
                        .buttonStyle(ChipStyle(isOn: isSelected))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .safeAreaPadding(.horizontal, Metrics.margin)
        .sensoryFeedback(.selection, trigger: model.scope)
    }
}

private struct SearchResultsView: View {
    let model: SearchModel
    let query: String

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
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
                Button("Try Again") { model.select(model.scope) }.secondaryAction()
            }
        } else {
            ProgressView()
        }
    }

    private func overview(_ found: SearchResults) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.sectionGap) {
                if let top = found.topResult { topResult(top).padding(.horizontal, Metrics.margin) }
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
            CoverColors(url: item.artworkURL) { tint in
                HStack(spacing: Metrics.gridGap) {
                    Artwork(url: item.artworkURL, side: 96, isCircle: item.isArtist)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Top Result").waveFont(.label).foregroundStyle(Color.waveSecondary)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(item.title).waveFont(.title).lineLimit(2)
                            if item.isExplicit { ExplicitBadge() }
                        }
                        Text(item.labelledCaption).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading)
                }
                .padding(Metrics.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(colors: tint.field, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous)
                )
            }
        }
        .buttonStyle(.plain)
        .itemActions(item)
    }

    private func list(_ items: [CatalogItem]) -> some View {
        List(Array(items.enumerated()), id: \.element.id) { index, item in
            let row = ItemRow(item: item) { open(item) }.tintedListRow(index: index, count: items.count)
            if case .track(let track) = item { row.queueSwipe(track, player: services.player) } else { row }
        }
        .listStyle(.plain)
        .listRowSpacing(Metrics.connectedGap)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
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
