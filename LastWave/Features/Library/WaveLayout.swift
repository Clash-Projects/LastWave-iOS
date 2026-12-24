import SwiftUI

/// Widest a page gets on an iPad.
private let pageWidth: CGFloat = 920

extension View {
    /// A plain `List` whose rows are connected cards or stand open on the page.
    func waveList() -> some View {
        listStyle(.plain)
            .listRowSpacing(Metrics.connectedGap)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .frame(maxWidth: pageWidth)
    }

    /// The surface behind a whole screen.
    func wavePage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.waveBackground)
    }

    /// One row of a connected group in a `waveList`.
    func cardRow(index: Int, count: Int) -> some View {
        modifier(CardRow(index: index, count: count))
    }

    /// A row of a `waveList` that brings its own surface, or needs none.
    func openRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Small pill for a choice or a side action, with a full-size touch target.
    func waveChip(isOn: Bool = false) -> some View {
        waveFont(.label)
            .foregroundStyle(isOn ? Color.waveOnAccent : Color.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isOn ? Color.waveAccent : Color.waveControl, in: .capsule)
            .frame(minHeight: Metrics.minTapTarget)
            .contentShape(.rect)
    }
}

private struct CardRow: ViewModifier {
    let index: Int
    let count: Int
    @Environment(\.editMode) private var editMode

    func body(content: Content) -> some View {
        // The system puts its delete and move controls near the screen edge, so the card grows to hold them.
        let margin: CGFloat = editMode?.wrappedValue.isEditing == true ? 8 : Metrics.margin
        content
            .listRowInsets(EdgeInsets(top: 4, leading: Metrics.margin + 12, bottom: 4, trailing: Metrics.margin + 12))
            .listRowBackground(Color.clear.connectedRow(index: index, count: count).padding(.horizontal, margin))
            .listRowSeparator(.hidden)
    }
}

/// Section title as a row of a `waveList`.
struct ListHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        WaveSectionTitle(title)
            .padding(.top, Metrics.sectionGap)
            .padding(.bottom, 12)
            .openRow()
    }
}

/// Scrolling page of cards and `ConnectedGroup`s.
struct WaveScrollPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionGap) { content }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: pageWidth)
                .frame(maxWidth: .infinity)
        }
        .background(Color.waveBackground)
    }
}

/// Connected rows outside a `List`: each view in `content` becomes one row.
struct ConnectedGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { WaveSectionTitle(title) }
            VStack(spacing: Metrics.connectedGap) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        row
                            .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .connectedRow(index: index, count: rows.count)
                    }
                }
            }
            if let footer { Text(footer).font(.footnote).foregroundStyle(Color.waveSecondary) }
        }
    }
}

/// Name on the left, value or control on the right, or under it when the text is too large.
struct ValueRow<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(title)
                Spacer(minLength: 0)
                trailing
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Metrics.minTapTarget)
        .contentShape(.rect)
    }
}
