import SwiftUI

/// Makes a picture of a few chosen lines to share.
struct LyricShareView: View {
    static let limit = 6

    let track: Track
    let lines: [LyricLine]
    /// The line that was sung when the page opened.
    let firstChoice: LyricLine.ID?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var chosen: Set<LyricLine.ID> = []
    @State private var cover: UIImage?
    @State private var palette: ArtworkPalette?
    @State private var picture: UIImage?

    private var card: LyricCard {
        LyricCard(
            title: track.title, artist: track.artistLine, lines: lines.filter { chosen.contains($0.id) }.map(\.text), cover: cover,
            demoSeed: track.artworkURL?.scheme == "demo" ? track.artworkURL?.lastPathComponent : nil,
            colors: (palette ?? .neutral).background(for: scheme).map { Color($0) }
        )
    }

    var body: some View {
        NavigationStack {
            WaveScrollPage {
                card
                    .environment(\.colorScheme, scheme)
                    .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                ConnectedGroup(title: "Lines", footer: "Choose up to \(Self.limit).") {
                    ForEach(lines) { line in
                        let isOn = chosen.contains(line.id)
                        Button { toggle(line.id) } label: {
                            HStack(spacing: 12) {
                                Text(line.text)
                                Spacer(minLength: 0)
                                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isOn ? Color.waveAccent : Color.waveSecondary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(!isOn && chosen.count >= Self.limit)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
            .navigationTitle("Share Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let picture, !chosen.isEmpty {
                        let image = Image(uiImage: picture)
                        ShareLink(item: image, preview: SharePreview(track.title, image: image))
                    }
                }
            }
        }
        .onAppear { if chosen.isEmpty, let first = firstChoice ?? lines.first?.id { chosen = [first] } }
        .loadPalette(of: track.artworkURL, into: $palette)
        .task {
            if let url = track.artworkURL, url.scheme != "demo" { cover = await ArtworkLoader.shared.image(for: url, side: 420) }
        }
        .task(id: [AnyHashable(chosen), AnyHashable(cover), AnyHashable(palette), AnyHashable(scheme)]) { draw() }
    }

    private func toggle(_ id: LyricLine.ID) {
        if chosen.remove(id) == nil { chosen.insert(id) }
    }

    private func draw() {
        let renderer = ImageRenderer(content: card.frame(width: 360).environment(\.colorScheme, scheme))
        // 1080 pixels wide, which is what stories use.
        renderer.scale = 3
        picture = renderer.uiImage
    }
}

struct LyricCard: View {
    let title: String
    let artist: String
    let lines: [String]
    let cover: UIImage?
    let demoSeed: String?
    let colors: [Color]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                Group {
                    if let cover {
                        Image(uiImage: cover).resizable()
                    } else if let demoSeed {
                        DemoCover(seed: demoSeed)
                    } else {
                        Color.waveControl
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: Metrics.artworkRadius(for: 56), style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).waveFont(.section)
                    Text(artist).font(.subheadline).foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                }
                .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(lines.enumerated()), id: \.offset) { Text($1).waveFont(.title).fixedSize(horizontal: false, vertical: true) }
            }
            Text("LastWave").waveFont(.label).foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
        }
        .foregroundStyle(Color.primary)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        // The picture looks the same whatever text size its maker uses.
        .dynamicTypeSize(.large)
    }
}
