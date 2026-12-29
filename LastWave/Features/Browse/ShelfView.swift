import SwiftUI

/// Apple Music-style editorial primitives shared by the Browse screens: hairline
/// separators instead of connected cards, small artwork corners, and section
/// headers closed by a rule. LastWave keeps its own accent throughout.
struct EditorialHairline: View {
    var leadingInset: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(height: 0.5)
            .padding(.leading, leadingInset)
            .accessibilityHidden(true)
    }
}

extension View {
    /// A hairline along the bottom edge, inset to where the row's text starts.
    func hairlineBelow(inset: CGFloat = 0, isVisible: Bool = true) -> some View {
        overlay(alignment: .bottom) {
            if isVisible { EditorialHairline(leadingInset: inset) }
        }
    }

    /// Small editorial artwork corners. `Artwork` rounds generously by size;
    /// clipping again here tightens shelf and row covers to Apple's radius.
    func editorialCorners(_ radius: CGFloat = 8) -> some View {
        clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

/// One titled row of songs or cards that scrolls sideways.
struct ShelfView: View {
    let shelf: Shelf
    /// The artist whose page this is on; album cards there show the year instead of the name.
    var pageArtist: ArtistSummary.ID?
    /// False in search, where the other results are other versions rather than what should play next.
    var playsWholeShelf = true
    var seeAll: (() -> Void)?
    /// Apple's canonical section name, when the catalogue's own title differs.
    var titleOverride: String?
    var showsHeader = true

    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsHeader {
                ShelfHeader(title: titleOverride ?? shelf.title, subtitle: titleOverride == nil ? shelf.subtitle : nil, button: seeAll.map { (title: "See All", action: $0) })
                    .padding(.horizontal, Metrics.margin)
            }
            ScrollView(.horizontal) {
                switch shelf.style {
                case .songs: songs
                case .cards: cards
                }
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .safeAreaPadding(.horizontal, Metrics.margin)
        }
    }

    private var songs: some View {
        LazyHStack(alignment: .top, spacing: Metrics.gridGap) {
            ForEach(Array(stride(from: 0, to: shelf.items.count, by: 4)), id: \.self) { start in
                let column = shelf.items[start..<min(start + 4, shelf.items.count)]
                VStack(spacing: 0) {
                    ForEach(Array(column.enumerated()), id: \.element.id) { index, item in
                        // Row leading padding (12) + artwork (48) + gap (12).
                        ItemRow(item: item) { play(item) }
                            .hairlineBelow(inset: 72, isVisible: index < column.count - 1)
                    }
                }
                .containerRelativeFrame(.horizontal) { length, _ in
                    // The margins are taken off `length`. Wide screens hold more than one column.
                    let width = length + 2 * Metrics.margin
                    return width * 0.88 / max(1, (width / 360).rounded(.down))
                }
            }
        }
        .scrollTargetLayout()
    }

    private var cards: some View {
        let side = typeSize.isAccessibilitySize ? Metrics.detailArtwork : Metrics.cardArtwork
        return ZStack(alignment: .topLeading) {
            // A lazy row is as high as the cards on screen; this keeps the height still while it scrolls.
            HStack(alignment: .top, spacing: 0) {
                ForEach(shelf.items) { CardText(item: $0, pageArtist: pageArtist).frame(width: side) }
            }
            .padding(.top, side + 6)
            .fixedSize()
            .frame(width: 0, alignment: .leading)
            .hidden()

            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(shelf.items) { item in
                    ItemCard(item: item, side: side, pageArtist: pageArtist) { play(item) }
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content.scaleEffect(phase.isIdentity ? 1 : 0.97).opacity(phase.isIdentity ? 1 : 0.9)
                        }
                }
            }
            .scrollTargetLayout()
        }
    }

    private func play(_ item: CatalogItem) {
        guard case .track(let track) = item else { return }
        guard playsWholeShelf else { return services.player.play([track], startingAt: 0) }
        let tracks = shelf.items.compactMap { if case .track(let track) = $0 { track } else { nil } }
        services.player.play(tracks, startingAt: tracks.firstIndex(of: track) ?? 0)
    }
}

struct ShelfHeader: View {
    let title: String
    var subtitle: String?
    var button: (title: String, action: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .lastTextBaseline, spacing: Metrics.gridGap) {
                VStack(alignment: .leading, spacing: 1) {
                    if let subtitle {
                        Text(subtitle).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                    Text(title)
                        .font(.title2.weight(.bold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                if let button {
                    Button(action: button.action) {
                        HStack(spacing: 3) {
                            Text(button.title)
                            if button.title == "See All" {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .accessibilityHidden(true)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.waveAccent)
                        .frame(minHeight: Metrics.minTapTarget)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -10)
                }
            }
            EditorialHairline()
        }
    }
}

/// Small pill for choices and side actions.
struct ChipStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(isOn ? Color.waveOnAccent : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(isOn ? Color.waveAccent : Color.waveControl, in: .capsule)
            .frame(minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct ItemCard: View {
    let item: CatalogItem
    let side: CGFloat
    var pageArtist: ArtistSummary.ID?
    /// Runs for songs; everything else opens its page.
    let play: () -> Void

    @Environment(Navigator.self) private var navigator
    @Environment(AppServices.self) private var services

    /// Video thumbnails are square, or 16:9 when Square Video
    /// Thumbnails is off in Content Preferences.
    private var artworkHeight: CGFloat {
        item.track?.isVideo == true && !services.settings.squareVideoThumbnails ? side * 9 / 16 : side
    }

    var body: some View {
        Button {
            if let route = item.route { navigator.open(route) } else { play() }
        } label: {
            VStack(alignment: item.isArtist ? .center : .leading, spacing: 6) {
                Artwork(url: item.artworkURL, side: side, isCircle: item.isArtist, track: item.track)
                    .frame(width: side, height: artworkHeight)
                    .clipped()
                    .modifier(EditorialArtworkCorners(isCircle: item.isArtist))
                CardText(item: item, pageArtist: pageArtist)
            }
            .frame(width: side)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .itemActions(item)
    }
}

/// Tightens square artwork to an 8pt corner; artist circles are left alone.
struct EditorialArtworkCorners: ViewModifier {
    let isCircle: Bool

    func body(content: Content) -> some View {
        if isCircle { content } else { content.editorialCorners() }
    }
}

private struct CardText: View {
    let item: CatalogItem
    let pageArtist: ArtistSummary.ID?

    var body: some View {
        VStack(alignment: item.isArtist ? .center : .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                // Subheadline is 15pt and footnote 13pt at the default size.
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if item.isExplicit { ExplicitBadge() }
            }
            if let caption = item.caption(on: pageArtist), !caption.isEmpty {
                Text(caption).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
            }
        }
        .multilineTextAlignment(item.isArtist ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: item.isArtist ? .center : .leading)
    }
}

/// A song row, or the same row for an album, artist or playlist, which opens its page.
struct ItemRow: View {
    let item: CatalogItem
    let play: () -> Void

    @Environment(Navigator.self) private var navigator

    var body: some View {
        if case .track(let track) = item {
            TrackRow(track: track, action: play)
        } else {
            Button {
                if let route = item.route { navigator.open(route) }
            } label: {
                HStack(spacing: 12) {
                    Artwork(url: item.artworkURL, side: Metrics.rowArtwork, isCircle: item.isArtist)
                        .modifier(EditorialArtworkCorners(isCircle: item.isArtist))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(item.title).font(.body).lineLimit(1)
                            if item.isExplicit { ExplicitBadge() }
                        }
                        Text(item.labelledCaption).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .padding(.vertical, 6)
                .frame(minHeight: 60)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .itemActions(item)
        }
    }
}
