import SwiftUI

/// Library, overhauled 1.7.0: hero, quick tiles with real counts, filter,
/// continue listening, playlist grid, saved albums/artists, smart cache, Wrapped.
struct LibraryView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var filter = ""

    var body: some View {
        let library = services.library
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.sectionGap) {
                hero(library)
                filterField
                if filter.isEmpty {
                    quickTiles(library)
                    continueListening(library)
                    playlists(library)
                    savedAlbums(library)
                    savedArtists(library)
                    smartCache
                    wrapped
                } else {
                    filtered(library)
                }
            }
            .padding(.top, Metrics.gridGap)
            .padding(.bottom, Metrics.sectionGap)
            .readableWidth()
        }
        .tabScreen()
        .navigationTitle("Library")
    }

    // MARK: Hero

    private func hero(_ library: any LibraryStoring) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Library").waveFont(.display).accessibilityAddTraits(.isHeader)
                    Text("Everything you have saved, in one place.")
                        .font(.subheadline).opacity(0.85)
                }
                Spacer(minLength: 0)
                NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape.fill") }
                    .buttonStyle(WaveCircleStyle(isGlass: true))
                    .accessibilityLabel("Settings")
            }
            HStack(spacing: 18) {
                figure(library.liked.count, "Liked")
                figure(library.playlists.count, "Playlists")
                figure(library.savedAlbums.count, "Albums")
                figure(DownloadGroups(services.downloads.items).finished.count, "Offline")
            }
        }
        .foregroundStyle(Color.waveOnAccent)
        .padding(Metrics.margin)
        .background(
            LinearGradient(colors: [Color.waveAccent, Color.waveAccent.opacity(0.45)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: .rect(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1) }
        .padding(.horizontal, Metrics.margin)
    }

    private func figure(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value.formatted()).waveFont(.section)
            Text(label).font(.caption).opacity(0.8)
        }
    }

    private var filterField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.waveSecondary)
            TextField("Filter your library", text: $filter)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !filter.isEmpty {
                Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Color.waveSecondary)
                    .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: Metrics.minTapTarget)
        .waveCard(padding: 0)
        .padding(.horizontal, Metrics.margin)
    }

    // MARK: Quick tiles

    private func quickTiles(_ library: any LibraryStoring) -> some View {
        let downloaded = DownloadGroups(services.downloads.items).finished.count
        let columns = typeSize.isAccessibilitySize ? 1 : sizeClass == .regular ? 4 : 2
        return VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Quick Access").padding(.horizontal, Metrics.margin)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
                tile("Liked Songs", "heart.fill", songCount(library.liked.count), .likedSongs, covers: library.liked)
                tile("Downloads", "arrow.down.circle.fill", songCount(downloaded), .downloads, covers: [])
                tile("History", "clock.fill", counted(library.history.count, "play"), .history, covers: lastPlayed(library.history))
                tile("Playlists", "music.note.list", counted(library.playlists.count, "playlist"), nil, covers: library.playlists.flatMap { Array($0.tracks.prefix(1)) })
                tile("Albums", "square.stack.fill", counted(library.savedAlbums.count, "album"), .savedAlbums, covers: [])
                tile("Artists", "music.mic", counted(library.savedArtists.count, "artist"), .savedArtists, covers: [])
                tile("Podcasts", "mic.fill", counted(services.podcastStore.followed.count, "show"), .podcasts, covers: [])
                tile("Wrapped", "sparkles", "Your stats story", .stats, covers: [])
            }
            .padding(.horizontal, Metrics.margin)
        }
    }

    @ViewBuilder
    private func tile(_ title: String, _ symbol: String, _ detail: String, _ route: Route?, covers: [Track]) -> some View {
        let label = VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: symbol).font(.headline)
                    .foregroundStyle(Color.waveOnAccent)
                    .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                    .background(Color.waveAccent, in: .rect(cornerRadius: 14, style: .continuous))
                Spacer(minLength: 0)
                if !covers.isEmpty, !typeSize.isAccessibilitySize {
                    HStack(spacing: -26) {
                        ForEach(Array(covers.prefix(3).enumerated()), id: \.element.id) { index, track in
                            Artwork(track: track, side: 52).zIndex(Double(-index))
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).waveFont(.section).lineLimit(1).minimumScaleFactor(0.7)
                Text(detail).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .waveCard(padding: 16)
        .contentShape(.rect)

        if let route {
            NavigationLink(value: route) { label }.buttonStyle(WaveCardStyle())
                .accessibilityLabel("\(title), \(detail)")
        } else {
            label.accessibilityLabel("\(title), \(detail)")
        }
    }

    // MARK: Continue

    @ViewBuilder
    private func continueListening(_ library: any LibraryStoring) -> some View {
        let tracks = lastPlayed(library.history)
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    WaveSectionTitle("Continue Listening")
                    Spacer(minLength: 0)
                    NavigationLink(value: Route.history) { Text("History").font(.subheadline.weight(.semibold)) }
                        .foregroundStyle(Color.waveAccent)
                }
                .padding(.horizontal, Metrics.margin)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(Array(tracks.prefix(12).enumerated()), id: \.element.id) { index, track in
                            Button { services.player.play(Array(tracks.prefix(12)), startingAt: index) } label: {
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

    private func lastPlayed(_ history: [HistoryEntry]) -> [Track] {
        history.prefix(80).reduce(into: []) { songs, entry in
            if !songs.contains(where: { $0.id == entry.track.id }) { songs.append(entry.track) }
        }
    }

    // MARK: Playlists

    private func playlists(_ library: any LibraryStoring) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                WaveSectionTitle("Your Playlists")
            }
            .padding(.horizontal, Metrics.margin)

            if library.playlists.isEmpty {
                Text("No playlists yet. Create one, or import a playlist you already have.")
                    .font(.subheadline).foregroundStyle(Color.waveSecondary)
                    .padding(.horizontal, Metrics.margin)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                                         count: sizeClass == .regular ? 4 : 2), spacing: 18) {
                    ForEach(library.playlists) { playlist in
                        PlaylistCard(playlist: playlist)
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }

            NewPlaylistButton { name in
                navigator.open(.userPlaylist(library.createPlaylist(named: name, tracks: []).id))
            }
            .waveCard(padding: 12)
            .padding(.horizontal, Metrics.margin)
            Button { navigator.open(.importing) } label: {
                Label("Import Playlist", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.waveAccent)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Metrics.margin)
        }
    }

    // MARK: Saved

    @ViewBuilder
    private func savedAlbums(_ library: any LibraryStoring) -> some View {
        if !library.savedAlbums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    WaveSectionTitle("Saved Albums")
                    Spacer(minLength: 0)
                    NavigationLink(value: Route.savedAlbums) { Text("See All").font(.subheadline.weight(.semibold)) }
                        .foregroundStyle(Color.waveAccent)
                }
                .padding(.horizontal, Metrics.margin)
                AlbumGrid(albums: Array(library.savedAlbums.prefix(sizeClass == .regular ? 8 : 4))) { _ in }
                    .padding(.horizontal, Metrics.margin)
            }
        }
    }

    @ViewBuilder
    private func savedArtists(_ library: any LibraryStoring) -> some View {
        if !library.savedArtists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    WaveSectionTitle("Saved Artists")
                    Spacer(minLength: 0)
                    NavigationLink(value: Route.savedArtists) { Text("See All").font(.subheadline.weight(.semibold)) }
                        .foregroundStyle(Color.waveAccent)
                }
                .padding(.horizontal, Metrics.margin)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(Array(library.savedArtists.prefix(15))) { artist in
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

    // MARK: Smart cache + Wrapped

    private var smartCache: some View {
        NavigationLink(value: Route.downloads) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle.fill").font(.title2)
                    .foregroundStyle(Color.waveAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(services.settings.smartCacheEnabled ? "Smart Cache on" : "Smart Cache off")
                        .font(.headline)
                    Text(cacheDetail).font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Color.waveSecondary)
            }
            .waveCard(padding: 16)
            .contentShape(.rect)
        }
        .buttonStyle(WaveCardStyle())
        .padding(.horizontal, Metrics.margin)
    }

    private var cacheDetail: String {
        let size = services.downloads.totalBytes.formatted(.byteCount(style: .file))
        if services.settings.smartCacheEnabled {
            let cap = (Int64(services.settings.smartCacheCapMB) * 1_000_000).formatted(.byteCount(style: .file))
            return "\(size) offline · limit \(cap)"
        }
        return "\(size) offline · tap to manage downloads"
    }

    private var wrapped: some View {
        NavigationLink(value: Route.stats) {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.title2.weight(.bold))
                    .foregroundStyle(Color.waveOnAccent)
                    .frame(width: 52, height: 52).background(.white.opacity(0.22), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your Wrapped").font(.headline)
                    Text("Stats, heatmap and your story — with music.").font(.subheadline).opacity(0.85)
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
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Playlists").padding(.horizontal, Metrics.margin)
                ForEach(playlists) { playlist in
                    Button { navigator.open(.userPlaylist(playlist.id)) } label: { PlaylistRow(playlist: playlist) }
                        .buttonStyle(.plain).waveCard(padding: 12)
                        .padding(.horizontal, Metrics.margin)
                }
            }
        }
        if !liked.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Liked Songs").padding(.horizontal, Metrics.margin)
                ForEach(Array(liked.prefix(20).enumerated()), id: \.element.id) { index, track in
                    Button { services.player.play(Array(liked.prefix(20)), startingAt: index) } label: {
                        HStack(spacing: 12) {
                            Artwork(track: track, side: Metrics.rowArtwork)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title).lineLimit(1)
                                Text(track.artistLine).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill").foregroundStyle(Color.waveAccent)
                        }.contentShape(.rect)
                    }
                    .buttonStyle(.plain).waveCard(padding: 12)
                    .padding(.horizontal, Metrics.margin)
                }
            }
        }
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Albums").padding(.horizontal, Metrics.margin)
                AlbumGrid(albums: albums) { _ in }.padding(.horizontal, Metrics.margin)
            }
        }
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                WaveSectionTitle("Artists").padding(.horizontal, Metrics.margin)
                ForEach(artists) { artist in
                    Button { navigator.open(.artist(artist)) } label: {
                        HStack(spacing: 12) {
                            Artwork(url: artist.artworkURL, side: Metrics.rowArtwork, isCircle: true)
                            Text(artist.name)
                            Spacer(minLength: 0)
                        }.contentShape(.rect)
                    }
                    .buttonStyle(.plain).waveCard(padding: 12)
                    .padding(.horizontal, Metrics.margin)
                }
            }
        }
    }
}

private struct PlaylistCard: View {
    let playlist: UserPlaylist

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var isDeleting = false

    var body: some View {
        Button { navigator.open(.userPlaylist(playlist.id)) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    if playlist.tracks.isEmpty {
                        RoundedRectangle(cornerRadius: Metrics.cardRadius - 8, style: .continuous)
                            .fill(LinearGradient(colors: [Color.waveAccent.opacity(0.8), Color.waveAccent.opacity(0.35)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay { Image(systemName: "music.note.list").font(.largeTitle).foregroundStyle(Color.waveOnAccent) }
                    } else {
                        Artwork(track: playlist.tracks.first)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !playlist.tracks.isEmpty {
                        Button { services.player.play(playlist.tracks, startingAt: 0) } label: {
                            Image(systemName: "play.fill").font(.caption.weight(.bold))
                                .foregroundStyle(Color.waveOnAccent)
                                .frame(width: 36, height: 36)
                                .background(Color.waveAccent, in: .circle)
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        .accessibilityLabel("Play \(playlist.name)")
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(songCount(playlist.tracks.count))
                        .font(.footnote).foregroundStyle(Color.waveSecondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(WaveCardStyle())
        .contextMenu {
            if !playlist.tracks.isEmpty {
                Button("Play", systemImage: "play.fill") { services.player.play(playlist.tracks, startingAt: 0) }
                Button("Shuffle", systemImage: "shuffle") { services.player.play(playlist.tracks.shuffled(), startingAt: 0) }
            }
            Button("Delete Playlist", systemImage: "trash", role: .destructive) { isDeleting = true }
        }
        .confirmationDialog("Delete “\(playlist.name)”?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) { services.library.deletePlaylist(playlist.id) }
        }
    }
}
