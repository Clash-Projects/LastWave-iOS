import SwiftUI

extension Color {
    /// Second lines. The system's secondary colour stays under 4.5:1 on a light card and on tinted pages.
    static let waveSecondary = Color.primary.opacity(0.7)
}

/// The song row used on every list. Tapping it runs `action`; the context menu and ellipsis share `TrackMenu`.
/// It brings its own padding, so `connectedRow` or `tintedListRow` goes straight on it.
struct TrackRow: View {
    enum Leading { case artwork, number(Int) }

    let track: Track
    var leading: Leading = .artwork
    let action: () -> Void

    @Environment(AppServices.self) private var services

    private var isCurrent: Bool { services.player.current?.id == track.id }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    leadingView
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(track.title)
                                .font(.body.weight(isCurrent ? .bold : .medium))
                                .lineLimit(1)
                            if track.isExplicit { ExplicitBadge() }
                        }
                        HStack(spacing: 4) {
                            if case .done = services.downloads.state(for: track.id) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .imageScale(.small)
                                    .accessibilityLabel("Downloaded")
                            } else if services.playCache.isCached(track.id) {
                                Image(systemName: "bolt.circle.fill")
                                    .imageScale(.small)
                                    .accessibilityLabel("Cached for offline")
                            }
                            Text(track.artistLine).lineLimit(1)
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.waveSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])

            Menu { TrackMenu(track: track) } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.waveSecondary)
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.07), in: .circle)
                    .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More options for \(track.title)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .contextMenu { TrackMenu(track: track) }
    }

    @ViewBuilder
    private var leadingView: some View {
        switch leading {
        case .artwork:
            Artwork(track: track, side: Metrics.rowArtwork)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: Metrics.artworkRadius(for: Metrics.rowArtwork), style: .continuous)
                            .fill(.black.opacity(0.45))
                        PlayingIndicator().foregroundStyle(.white)
                    }
                }
        case .number(let number):
            Group {
                if isCurrent {
                    PlayingIndicator()
                } else {
                    Text(number, format: .number).foregroundStyle(Color.waveSecondary).monospacedDigit()
                }
            }
            .frame(width: 28)
        }
    }
}

struct PlayingIndicator: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        Image(systemName: "waveform")
            .symbolEffect(.variableColor.iterative, isActive: services.player.isPlaying)
            .accessibilityLabel(services.player.isPlaying ? "Playing" : "Paused")
    }
}

struct ExplicitBadge: View {
    var body: some View {
        Image(systemName: "e.square.fill")
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Explicit")
    }
}

/// Song actions, for a `Menu` or a `contextMenu`.
struct TrackMenu: View {
    let track: Track

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let isLiked = services.library.isLiked(track.id)
        Section {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { services.player.playNext([track]) }
            Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { services.player.append([track]) }
        }
        Section {
            Button(isLiked ? "Remove from Liked Songs" : "Like", systemImage: isLiked ? "heart.slash" : "heart") {
                services.library.setLiked(track, !isLiked)
            }
            Button("Add to Playlist…", systemImage: "text.badge.plus") { navigator.playlistPicker = .init(tracks: [track]) }
            if services.downloads.state(for: track.id) == nil {
                Button("Download", systemImage: "arrow.down.circle") { services.downloads.download([track]) }
            } else {
                Button("Remove Download", systemImage: "trash", role: .destructive) { services.downloads.remove(track.id) }
            }
        }
        Section {
            if let album = track.album, let id = album.id {
                Button("Go to Album", systemImage: "square.stack") {
                    navigator.open(.album(AlbumSummary(id: id, title: album.title, artists: track.artists, artworkURL: track.artworkURL)))
                }
            }
            if let podcast = track.podcast, let id = podcast.id {
                Button("Go to Podcast", systemImage: "mic") {
                    navigator.open(.podcast(PodcastShow(id: id, title: podcast.title)))
                }
            }
            if let artist = track.artists.first, let id = artist.id {
                Button("Go to Artist", systemImage: "music.mic") {
                    navigator.open(.artist(ArtistSummary(id: id, name: artist.name)))
                }
            }
            Button("Watch Video", systemImage: "play.rectangle") { navigator.video = track }
            if let link = URL(string: "https://music.youtube.com/watch?v=\(track.id)") {
                ShareLink(item: link)
            }
        }
    }
}
