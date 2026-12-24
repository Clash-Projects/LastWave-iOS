import SwiftUI

/// One titled row of songs or cards that scrolls sideways.
struct ShelfView: View {
    let shelf: Shelf
    /// The artist whose page this is on; album cards there show the year instead of the name.
    var pageArtist: ArtistSummary.ID?
    /// False in search, where the other results are other versions rather than what should play next.
    var playsWholeShelf = true
    var seeAll: (() -> Void)?

    @Environment(AppServices.self) private var services
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: shelf.title, subtitle: shelf.subtitle, button: seeAll.map { (title: "See All", action: $0) })
                .padding(.horizontal, Metrics.margin)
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
                    ForEach(column) { item in
                        if item.id != column.first?.id { Divider().padding(.leading, Metrics.rowArtwork + 12) }
                        ItemRow(item: item) { play(item) }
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
            .padding(.top, side + 8)
            .fixedSize()
            .frame(width: 0, alignment: .leading)
            .hidden()

            LazyHStack(alignment: .top, spacing: Metrics.gridGap) {
                ForEach(shelf.items) { item in
                    ItemCard(item: item, side: side, pageArtist: pageArtist) { play(item) }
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
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: Metrics.gridGap)
            if let button {
                Button(action: button.action) {
                    Text(button.title).padding(12).contentShape(.rect).padding(-12)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

struct ItemCard: View {
    let item: CatalogItem
    let side: CGFloat
    var pageArtist: ArtistSummary.ID?
    /// Runs for songs; everything else opens its page.
    let play: () -> Void

    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button {
            if let route = item.route { navigator.open(route) } else { play() }
        } label: {
            VStack(spacing: 8) {
                Artwork(url: item.artworkURL, side: side, isCircle: item.isArtist)
                CardText(item: item, pageArtist: pageArtist)
            }
            .frame(width: side)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .itemActions(item)
    }
}

private struct CardText: View {
    let item: CatalogItem
    let pageArtist: ArtistSummary.ID?

    var body: some View {
        VStack(alignment: item.isArtist ? .center : .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(item.title).font(.subheadline).lineLimit(2)
                if item.isExplicit { ExplicitBadge() }
            }
            if let caption = item.caption(on: pageArtist), !caption.isEmpty {
                Text(caption).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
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
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(item.title).lineLimit(1)
                            if item.isExplicit { ExplicitBadge() }
                        }
                        Text(item.labelledCaption).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 56)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .itemActions(item)
        }
    }
}
