import SwiftUI

extension Color {
    /// Second lines. The system's secondary colour stays under 4.5:1 on a light card and on tinted pages.
    static let waveSecondary = Color.primary.opacity(0.7)
}

/// The song row used on every list, in the Apple Music shape: 48-point
/// cover with a small corner radius, a 16-point title (semibold and in the
/// accent for the song that is playing), the artist quiet under it, a
/// hairline along the foot inset to the title, and a subtle ellipsis.
/// Tapping it runs `action`; the context menu and ellipsis share `TrackMenu`.
/// It brings its own padding, so `connectedRow` or `tintedListRow` goes straight on it.
struct TrackRow: View {
    enum Leading { case artwork, number(Int) }

    let track: Track
    var leading: Leading = .artwork
    let action: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var justFinished = false

    private var isCurrent: Bool { services.player.current?.id == track.id }
    private var isDownloaded: Bool {
        if case .done = services.downloads.state(for: track.id) { true } else { false }
    }

    /// Where the title starts: leading padding, the cover or number, the gap.
    private var hairlineInset: CGFloat {
        switch leading {
        case .artwork: 76
        case .number: 56
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    leadingView
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(track.title)
                                .font(.callout.weight(isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? Color.waveAccent : Color.primary)
                                .lineLimit(1)
                            if track.isExplicit { ExplicitBadge() }
                        }
                        HStack(spacing: 4) {
                            if !services.settings.hideSongStatus, services.playCache.isCached(track.id),
                               services.downloads.state(for: track.id) == nil {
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

            if !services.settings.hideSongStatus { downloadProgress }

            Menu { TrackMenu(track: track) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.waveSecondary)
                    .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More options for \(track.title)")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .frame(minHeight: 60)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 0.5)
                .padding(.leading, hairlineInset)
                .accessibilityHidden(true)
        }
        .contextMenu { TrackMenu(track: track) }
        .onChange(of: isDownloaded) { _, done in
            guard done else { justFinished = false; return }
            // Tick confirms completion, then disappears; no persistent badge.
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7)) { justFinished = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { justFinished = false }
            }
        }
        .onChange(of: track.id) { justFinished = false }
    }

    @ViewBuilder
    private var leadingView: some View {
        switch leading {
        case .artwork:
            Artwork(track: track, side: Metrics.rowArtwork)
                .clipShape(.rect(cornerRadius: 6, style: .continuous))
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(.black.opacity(0.45))
                        PlayingIndicator().foregroundStyle(.white)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
        case .number(let number):
            Group {
                if isCurrent {
                    PlayingIndicator().foregroundStyle(Color.waveAccent)
                } else {
                    Text(number, format: .number).foregroundStyle(Color.waveSecondary).monospacedDigit()
                }
            }
            .frame(width: 28)
        }
    }

    /// While a download waits or runs: a small ring and its percent. On
    /// completion a tick confirms briefly, then disappears for good.
    @ViewBuilder
    private var downloadProgress: some View {
        switch services.downloads.state(for: track.id) {
        case .downloading(let fraction):
            progressRing(fraction, label: "Downloading, \(Int((min(1, max(0, fraction)) * 100).rounded())) percent")
        case .queued:
            progressRing(0, label: "Queued for download")
        case .done where justFinished:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.waveAccent)
                .transition(.opacity.combined(with: .scale(scale: 0.7)))
                .accessibilityLabel("Downloaded")
        case .done, .failed, nil:
            EmptyView()
        }
    }

    private func progressRing(_ fraction: Double, label: String) -> some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.15), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: CGFloat(min(1, max(0, fraction))))
                    .stroke(Color.waveAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
            Text(min(1, max(0, fraction)), format: .percent.precision(.fractionLength(0)))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Color.waveSecondary)
        }
        .animation(.smooth, value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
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
