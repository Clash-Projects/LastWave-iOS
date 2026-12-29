import SwiftUI

/// Library in the Apple Music shape, in LastWave's accent: a large title, a
/// plain category list with accent symbols and hairlines, then shelves and
/// grids whose artwork takes a small corner radius under a bold section
/// header ruled off with a hairline. Same routes, counts and actions as
/// before; only the layout changed.
struct LibraryView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var filter = ""
    @AppStorage("pinnedPlaylistIDs") private var pinnedIDs = ""

    var body: some View {
        let library = services.library
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    header(library)
                    filterField
                }
                if filter.isEmpty {
                    recentlyAdded(library)
                    pinnedPlaylists(library)
                    categories(library)
                    continueListening(library)
                    playlists(library)
                    savedAlbums(library)
                    savedArtists(library)
                    moreRows
                } else {
                    filtered(library)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, Metrics.sectionGap)
            .readableWidth()
        }
        .tabScreen()
        .navigationTitle("Library")
    }

    // MARK: Header

    private func header(_ library: any LibraryStoring) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                Text("Library").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                NavigationLink(value: Route.settings) {
                    Image(systemName: "gearshape")
                        .font(.title3)
                        .foregroundStyle(Color.waveAccent)
                        .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
            Text(summary(library))
                .font(.subheadline)
                .foregroundStyle(Color.waveSecondary)
        }
        .padding(.horizontal, Metrics.margin)
    }

    private func summary(_ library: any LibraryStoring) -> String {
        let offline = DownloadGroups(services.downloads.items).finished.count
        return "\(library.liked.count.formatted()) Liked · \(library.playlists.count.formatted()) Playlists · \(library.savedAlbums.count.formatted()) Albums · \(offline.formatted()) Offline"
    }

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.waveSecondary)
                .accessibilityHidden(true)
            TextField("Filter your library", text: $filter)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !filter.isEmpty {
                Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Color.waveSecondary)
                    .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
        .background(Color.waveControl, in: .rect(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, Metrics.margin)
    }

    // MARK: Categories

    /// The Apple Music category list: accent symbol, plain title, the count
    /// quiet at the trailing edge, hairlines inset to the title.
    private func categories(_ library: any LibraryStoring) -> some View {
        let downloaded = DownloadGroups(services.downloads.items).finished.count
        return VStack(spacing: 0) {
            categoryRow("Liked Songs", "heart.fill", songCount(library.liked.count), .likedSongs, isFirst: true)
            categoryRow("Downloads", "arrow.down.circle.fill", songCount(downloaded), .downloads)
            categoryRow("History", "clock.fill", counted(library.history.count, "play"), .history)
            categoryRow("Playlists", "music.note.list", counted(library.playlists.count, "playlist"), nil)
            categoryRow("Albums", "square.stack.fill", counted(library.savedAlbums.count, "album"), .savedAlbums)
            categoryRow("Artists", "music.mic", counted(library.savedArtists.count, "artist"), .savedArtists)
            categoryRow("Podcasts", "mic.fill", counted(services.podcastStore.followed.count, "show"), .podcasts)
            categoryRow("Wrapped", "sparkles", "Your stats story", .stats)
        }
        .appleGroupCard()
        .padding(.horizontal, Metrics.margin)
    }

    @ViewBuilder
    private func categoryRow(_ title: String, _ symbol: String, _ detail: String, _ route: Route?, isFirst: Bool = false) -> some View {
        let label = VStack(spacing: 0) {
            if !isFirst { hairline.padding(.leading, 58) }
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.waveAccent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(title).font(.body)
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    Text(detail).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Color.waveSecondary.opacity(0.6)).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }

        if let route {
            NavigationLink(value: route) { label }.buttonStyle(.plain)
                .accessibilityLabel("\(title), \(detail)")
        } else {
            label.accessibilityLabel("\(title), \(detail)")
        }
    }

    // MARK: Section headers

    private var hairline: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5)
    }

    private func sectionHeader<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                trailing()
            }
            hairline
        }
        .padding(.horizontal, Metrics.margin)
    }

    private func sectionHeader(_ title: String) -> some View {
        sectionHeader(title) { EmptyView() }
    }

    private func seeAll(_ title: String, route: Route) -> some View {
        NavigationLink(value: route) { Text(title).font(.subheadline) }
            .foregroundStyle(Color.waveAccent)
    }


    // MARK: Recently Added + Pinned

    private var pinnedSet: Set<String> { Set(pinnedIDs.split(separator: ",").map(String.init)) }

    @ViewBuilder
    private func recentlyAdded(_ library: any LibraryStoring) -> some View {
        let albums = Array(library.savedAlbums.prefix(4))
        let playlists = Array(library.playlists.prefix(2))
        let liked = Array(library.liked.prefix(4))
        if !albums.isEmpty || !playlists.isEmpty || !liked.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Recently Added") { seeAll("Liked Songs", route: .likedSongs) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: sizeClass == .regular ? 4 : 2), spacing: 20) {
                    ForEach(albums) { album in
                        Button { navigator.open(.album(album)) } label: {
                            recentCard(url: album.artworkURL, title: album.title, detail: album.artists.first?.name ?? "Album")
                        }.buttonStyle(.plain)
                    }
                    ForEach(playlists) { playlist in PlaylistCard(playlist: playlist) }
                    ForEach(Array(liked.enumerated()), id: \.element.id) { index, track in
                        Button { services.player.play(liked, startingAt: index) } label: {
                            recentCard(url: track.artworkURL, title: track.title, detail: track.artistLine)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }
        }
    }

    private func recentCard(url: URL?, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Artwork(url: url)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(detail).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
            }
        }
        .contentShape(.rect)
    }

    @ViewBuilder
    private func pinnedPlaylists(_ library: any LibraryStoring) -> some View {
        let pinned = library.playlists.filter { pinnedSet.contains($0.id.uuidString) }
        let shown = pinned.isEmpty ? Array(library.playlists.prefix(4)) : pinned
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader(pinned.isEmpty ? "Playlists" : "Pinned Playlists")
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(shown) { playlist in
                            PlaylistCard(playlist: playlist).frame(width: 148)
                        }
                    }
                }.scrollIndicators(.hidden).safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }

    // MARK: Continue

    @ViewBuilder
    private func continueListening(_ library: any LibraryStoring) -> some View {
        let tracks = lastPlayed(library.history)
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Continue Listening") { seeAll("History", route: .history) }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(tracks.prefix(12).enumerated()), id: \.element.id) { index, track in
                            Button { services.player.play(Array(tracks.prefix(12)), startingAt: index) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Artwork(url: track.artworkURL, side: 148, track: track)
                                        .clipShape(.rect(cornerRadius: 8, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                        }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.title).font(.subheadline).lineLimit(1)
                                        Text(track.artistLine).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                                    }
                                }.frame(width: 148)
                            }.buttonStyle(.plain)
                        }
                    }
                }.scrollIndicators(.hidden).safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }

    private func lastPlayed(_ history: [HistoryEntry]) -> [Track] {
        history.prefix(80).reduce(into: []) { songs, entry in
            if !songs.contains(where: { $0.id == entry.track.id }) { songs.append(entry.track) }
        }
    }

    // MARK: Playlists

    private func playlists(_ library: any LibraryStoring) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Your Playlists")

            if library.playlists.isEmpty {
                Text("No playlists yet. Create one, or import a playlist you already have.")
                    .font(.subheadline).foregroundStyle(Color.waveSecondary)
                    .padding(.horizontal, Metrics.margin)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top),
                                         count: sizeClass == .regular ? 4 : 2), spacing: 20) {
                    ForEach(library.playlists) { playlist in
                        PlaylistCard(playlist: playlist)
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }

            VStack(spacing: 0) {
                NewPlaylistButton { name in
                    navigator.open(.userPlaylist(library.createPlaylist(named: name, tracks: []).id))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
                hairline.padding(.leading, 76)
                Button { navigator.open(.importing) } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.waveControl)
                            .frame(width: Metrics.rowArtwork, height: Metrics.rowArtwork)
                            .overlay {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.title3)
                                    .foregroundStyle(Color.waveAccent)
                            }
                            .accessibilityHidden(true)
                        Text("Import Playlist").font(.body)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.waveSecondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 60)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .appleGroupCard()
            .padding(.horizontal, Metrics.margin)
        }
    }

    // MARK: Saved

    @ViewBuilder
    private func savedAlbums(_ library: any LibraryStoring) -> some View {
        if !library.savedAlbums.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Saved Albums") { seeAll("See All", route: .savedAlbums) }
                AlbumGrid(albums: Array(library.savedAlbums.prefix(sizeClass == .regular ? 8 : 4))) { _ in }
                    .padding(.horizontal, Metrics.margin)
            }
        }
    }

    @ViewBuilder
    private func savedArtists(_ library: any LibraryStoring) -> some View {
        if !library.savedArtists.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Saved Artists") { seeAll("See All", route: .savedArtists) }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(library.savedArtists.prefix(15))) { artist in
                            NavigationLink(value: Route.artist(artist)) {
                                VStack(spacing: 6) {
                                    Artwork(url: artist.artworkURL, side: 76, isCircle: true)
                                    Text(artist.name).font(.subheadline).lineLimit(1).frame(width: 84)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }.scrollIndicators(.hidden).safeAreaPadding(.horizontal, Metrics.margin)
            }
        }
    }

    // MARK: Smart cache + Wrapped

    /// Two plain rows in one grouped card, the way Settings lists them.
    private var moreRows: some View {
        VStack(spacing: 0) {
            NavigationLink(value: Route.downloads) {
                moreRow(symbol: "arrow.down.circle.fill",
                        title: services.settings.smartCacheEnabled ? "Smart Cache on" : "Smart Cache off",
                        detail: cacheDetail)
            }
            .buttonStyle(.plain)
            hairline.padding(.leading, 58)
            NavigationLink(value: Route.stats) {
                moreRow(symbol: "sparkles",
                        title: "Your Wrapped",
                        detail: "Stats, heatmap and your story — with music.")
            }
            .buttonStyle(.plain)
        }
        .appleGroupCard()
        .padding(.horizontal, Metrics.margin)
    }

    private func moreRow(symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.waveAccent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body)
                Text(detail).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.waveSecondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .contentShape(.rect)
    }

    private var cacheDetail: String {
        let size = services.downloads.totalBytes.formatted(.byteCount(style: .file))
        if services.settings.smartCacheEnabled {
            let cap = (Int64(services.settings.smartCacheCapMB) * 1_000_000).formatted(.byteCount(style: .file))
            return "\(size) offline · limit \(cap)"
        }
        return "\(size) offline · tap to manage downloads"
    }

    // MARK: Filter results

    @ViewBuilder
    private func filtered(_ library: any LibraryStoring) -> some View {
        let query = filter.lowercased()
        let playlists = library.playlists.filter { $0.name.lowercased().contains(query) }
        let albums = library.savedAlbums.filter {
            $0.title.lowercased().contains(query) || $0.artists.contains { $0.name.lowercased().contains(query) }
        }
        let artists = library.savedArtists.filter { $0.name.lowercased().contains(query) }
        let liked = library.liked.filter {
            $0.title.lowercased().contains(query) || $0.artistLine.lowercased().contains(query)
        }

        if playlists.isEmpty && albums.isEmpty && artists.isEmpty && liked.isEmpty {
            ContentUnavailableView("No Matches", systemImage: "magnifyingglass",
                                   description: Text("Nothing in your library matches “\(filter)”."))
                .padding(.horizontal, Metrics.margin)
        }
        if !playlists.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Playlists")
                VStack(spacing: 0) {
                    ForEach(Array(playlists.enumerated()), id: \.element.id) { index, playlist in
                        if index > 0 { hairline.padding(.leading, 76) }
                        Button { navigator.open(.userPlaylist(playlist.id)) } label: { PlaylistRow(playlist: playlist) }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 2)
                    }
                }
                .appleGroupCard()
                .padding(.horizontal, Metrics.margin)
            }
        }
        if !liked.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Liked Songs")
                VStack(spacing: 0) {
                    ForEach(Array(liked.prefix(20).enumerated()), id: \.element.id) { index, track in
                        if index > 0 { hairline.padding(.leading, 76) }
                        Button { services.player.play(Array(liked.prefix(20)), startingAt: index) } label: {
                            HStack(spacing: 12) {
                                Artwork(track: track, side: Metrics.rowArtwork)
                                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title).font(.callout).lineLimit(1)
                                    Text(track.artistLine).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "play.fill").font(.footnote).foregroundStyle(Color.waveAccent)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 60)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .appleGroupCard()
                .padding(.horizontal, Metrics.margin)
            }
        }
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Albums")
                AlbumGrid(albums: albums) { _ in }.padding(.horizontal, Metrics.margin)
            }
        }
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Artists")
                VStack(spacing: 0) {
                    ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                        if index > 0 { hairline.padding(.leading, 76) }
                        Button { navigator.open(.artist(artist)) } label: {
                            HStack(spacing: 12) {
                                Artwork(url: artist.artworkURL, side: Metrics.rowArtwork, isCircle: true)
                                Text(artist.name).font(.body).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 60)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .appleGroupCard()
                .padding(.horizontal, Metrics.margin)
            }
        }
    }
}

private extension View {
    /// One grouped inset card: the small radius iOS Settings and Apple Music
    /// lists use, instead of the app's large card radius.
    func appleGroupCard() -> some View {
        background(Color.waveCard, in: .rect(cornerRadius: 12, style: .continuous))
    }
}

/// A playlist in the grid: small-radius cover, name and count under it,
/// the way Recently Added lays albums and playlists out.
private struct PlaylistCard: View {
    let playlist: UserPlaylist

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var isDeleting = false
    @AppStorage("pinnedPlaylistIDs") private var pinnedIDs = ""
    private var isPinned: Bool { pinnedIDs.split(separator: ",").contains(Substring(playlist.id.uuidString)) }

    var body: some View {
        Button { navigator.open(.userPlaylist(playlist.id)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    if playlist.tracks.isEmpty {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.waveControl)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                Image(systemName: "music.note.list")
                                    .font(.title)
                                    .foregroundStyle(Color.waveAccent)
                            }
                    } else {
                        Artwork(track: playlist.tracks.first)
                            .clipShape(.rect(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !playlist.tracks.isEmpty {
                        Button { services.player.play(playlist.tracks, startingAt: 0) } label: {
                            Image(systemName: "play.fill").font(.caption.weight(.bold))
                                .foregroundStyle(Color.waveOnAccent)
                                .frame(width: 32, height: 32)
                                .background(Color.waveAccent, in: .circle)
                        }
                        .buttonStyle(.plain)
                        .padding(6)
                        .accessibilityLabel("Play \(playlist.name)")
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(songCount(playlist.tracks.count))
                        .font(.footnote).foregroundStyle(Color.waveSecondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !playlist.tracks.isEmpty {
                Button("Play", systemImage: "play.fill") { services.player.play(playlist.tracks, startingAt: 0) }
                Button("Shuffle", systemImage: "shuffle") { services.player.play(playlist.tracks.shuffled(), startingAt: 0) }
            }
            Button(isPinned ? "Unpin Playlist" : "Pin Playlist", systemImage: isPinned ? "pin.slash" : "pin") {
                var ids = pinnedIDs.split(separator: ",").map(String.init)
                if isPinned { ids.removeAll { $0 == playlist.id.uuidString } } else { ids.append(playlist.id.uuidString) }
                pinnedIDs = ids.joined(separator: ",")
            }
            Button("Delete Playlist", systemImage: "trash", role: .destructive) { isDeleting = true }
        }
        .confirmationDialog("Delete “\(playlist.name)”?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) { services.library.deletePlaylist(playlist.id) }
        }
    }
}
