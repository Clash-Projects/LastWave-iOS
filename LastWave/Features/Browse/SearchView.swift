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
            VStack(alignment: .leading, spacing: 10) {
                if !isFocused, navigator.searchQuery.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Search").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                        EditorialHairline()
                    }
                }
                field
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 4)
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
        AppleSearchField(
            hint: "Songs, artists, albums",
            text: Binding { navigator.searchQuery } set: { enter($0) },
            isFocused: $isFocused
        ) {
            // Cancel: clear the query and hand the keyboard back.
            enter("")
            isFocused = false
        }
        .onSubmit { run(navigator.searchQuery) }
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
            VStack(spacing: 0) {
                ForEach(Array(texts.enumerated()), id: \.element) { index, text in
                    HStack(spacing: 0) {
                        Button { run(text) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                                Text(text).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 6)
                            .frame(minHeight: 44)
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
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit “\(text)”")
                    }
                    .hairlineBelow(inset: 28, isVisible: index < texts.count - 1)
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
            VStack(alignment: .leading, spacing: 28) {
                let recent = services.library.recentSearches.prefix(8)
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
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
                HStack(spacing: 10) {
                    shortcut("Name a Song", symbol: "waveform.badge.magnifyingglass", to: .recognition)
                    shortcut("Podcasts", symbol: "mic.fill", to: .podcasts)
                }
                .padding(.horizontal, Metrics.margin)
                VStack(alignment: .leading, spacing: 10) {
                    ShelfHeader(title: "Moods")
                    // Two columns on a phone, more where they fit, one for very large text.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 150), spacing: 10)], spacing: 10) {
                        ForEach(Self.moods, id: \.name) { mood in
                            Button { run("\(mood.name) music") } label: { tile(mood.name, mood.symbol, mood.color) }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }
            .padding(.top, 8)
            .padding(.bottom, Metrics.sectionGap)
        }
    }

    private func shortcut(_ title: String, symbol: String, to route: Route) -> some View {
        NavigationLink(value: route) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(Color.waveAccent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(Color.waveCard, in: .rect(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func tile(_ name: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(name).font(.headline).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .background { QuietField(color: color) }
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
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
        .padding(.vertical, 4)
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
            LazyVStack(alignment: .leading, spacing: 28) {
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
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Artwork(url: item.artworkURL, side: 72, isCircle: item.isArtist, track: item.track)
                        .modifier(EditorialArtworkCorners(isCircle: item.isArtist))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Top Result")
                            .font(.caption.weight(.semibold))
                            .textCase(.uppercase)
                            .foregroundStyle(Color.waveSecondary)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(item.title).font(.title3.weight(.bold)).lineLimit(2)
                            if item.isExplicit { ExplicitBadge() }
                        }
                        Text(item.labelledCaption).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.waveSecondary)
                        .accessibilityHidden(true)
                }
                EditorialHairline(leadingInset: 84)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .itemActions(item)
    }

    private func list(_ items: [CatalogItem]) -> some View {
        List(Array(items.enumerated()), id: \.element.id) { index, item in
            // Row leading padding (12) + artwork (48) + gap (12).
            let row = ItemRow(item: item) { open(item) }
                .hairlineBelow(inset: 72, isVisible: index < items.count - 1)
                .bareListRow()
            if case .track(let track) = item { row.queueSwipe(track, player: services.player, playNextOnSwipe: services.settings.playNextOnSwipe) } else { row }
        }
        .listStyle(.plain)
        .listRowSpacing(0)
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

/// Apple's search field: a 36pt rounded-10 well with a magnifier, a clear
/// button while typing, and Cancel beside it while focused. Local to Search
/// because the shared field is a glass capsule used by other screens.
private struct AppleSearchField: View {
    let hint: String
    @Binding var text: String
    let isFocused: FocusState<Bool>.Binding
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.waveSecondary)
                    .accessibilityHidden(true)
                TextField(hint, text: $text, prompt: .hint(hint))
                    .focused(isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !text.isEmpty {
                    Button {
                        text = ""
                        isFocused.wrappedValue = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.waveSecondary)
                            .frame(width: 28, height: 36)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(Color.waveControl, in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
            .onTapGesture { isFocused.wrappedValue = true }

            if isFocused.wrappedValue {
                Button("Cancel", action: cancel)
                    .font(.body)
                    .foregroundStyle(Color.waveAccent)
                    .frame(minHeight: Metrics.minTapTarget)
                    .contentShape(.rect)
                    .buttonStyle(.plain)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }
}
