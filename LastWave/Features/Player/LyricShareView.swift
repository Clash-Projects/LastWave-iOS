import SwiftUI
import UIKit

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
    @State private var style: LyricCardStyle = .gradient
    @State private var format: LyricCardFormat = .card
    @State private var font: WaveFontChoice = .rounded
    @State private var saved = false

    private var card: LyricCard {
        LyricCard(
            title: track.title, artist: track.artistLine, lines: lines.filter { chosen.contains($0.id) }.map(\.text), cover: cover,
            demoSeed: track.artworkURL?.scheme == "demo" ? track.artworkURL?.lastPathComponent : nil,
            colors: (palette ?? .neutral).background(for: scheme).map { Color($0) },
            style: style, font: font
        )
    }

    var body: some View {
        NavigationStack {
            WaveScrollPage {
                card
                    .environment(\.colorScheme, scheme)
                    .frame(width: format.previewWidth, height: format.previewHeight)
                    .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                ConnectedGroup(title: "Card") {
                    ValueRow(title: "Style") {
                        Menu {
                            Picker("Style", selection: $style) {
                                ForEach(LyricCardStyle.allCases) { Text($0.title).tag($0) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(style.title)
                                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                            }
                            .foregroundStyle(Color.waveSecondary)
                        }
                    }
                    ValueRow(title: "Format") {
                        Menu {
                            Picker("Format", selection: $format) {
                                ForEach(LyricCardFormat.allCases) { Text($0.title).tag($0) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(format.title)
                                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                            }
                            .foregroundStyle(Color.waveSecondary)
                        }
                    }
                    ValueRow(title: "Font") {
                        Menu {
                            Picker("Font", selection: $font) {
                                ForEach(WaveFontChoice.allCases) { Text($0.title).tag($0) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(font.title)
                                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                            }
                            .foregroundStyle(Color.waveSecondary)
                        }
                    }
                    if let picture, !chosen.isEmpty {
                        Button {
                            UIImageWriteToSavedPhotosAlbum(picture, nil, nil, nil)
                            saved = true
                        } label: {
                            Label(saved ? "Saved to Photos" : "Save to Photos", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                        }
                    }
                }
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
        .task(id: [AnyHashable(chosen), AnyHashable(cover), AnyHashable(palette), AnyHashable(scheme), AnyHashable(style), AnyHashable(format), AnyHashable(font)]) { saved = false; draw() }
    }

    private func toggle(_ id: LyricLine.ID) {
        if chosen.remove(id) == nil { chosen.insert(id) }
    }

    private func draw() {
        let renderer = ImageRenderer(content: card.frame(width: 360, height: format.height).environment(\.colorScheme, scheme))
        // 1080 pixels wide, which is what stories use.
        renderer.scale = 3
        picture = renderer.uiImage
    }
}

enum LyricCardStyle: String, CaseIterable, Identifiable {
    case gradient, artwork, black, paper
    var id: Self { self }
    var title: String {
        switch self {
        case .gradient: "Gradient"
        case .artwork: "Artwork Blur"
        case .black: "Pure Black"
        case .paper: "Paper"
        }
    }
}

enum LyricCardFormat: String, CaseIterable, Identifiable {
    case card, square, story
    var id: Self { self }
    var title: String {
        switch self {
        case .card: "Card"
        case .square: "Square"
        case .story: "Story"
        }
    }
    /// Rendered height at 360pt wide (x3 = pixels); nil hugs the lines.
    var height: CGFloat? {
        switch self {
        case .card: nil
        case .square: 360
        case .story: 640
        }
    }
    var previewWidth: CGFloat { self == .story ? 270 : 360 }
    var previewHeight: CGFloat? {
        switch self {
        case .card: nil
        case .square: 360
        case .story: 480
        }
    }
}

struct LyricCard: View {
    let title: String
    let artist: String
    let lines: [String]
    let cover: UIImage?
    let demoSeed: String?
    let colors: [Color]
    var style: LyricCardStyle = .gradient
    var font: WaveFontChoice = .rounded

    private var ink: Color { style == .paper ? .black : .primary }
    private var lyricFont: Font {
        if let name = font.fontName { return .custom(name, size: 26) }
        switch font {
        case .serif: return .system(size: 26, weight: .bold, design: .serif)
        case .mono: return .system(size: 24, weight: .bold, design: .monospaced)
        case .system: return .system(size: 26, weight: .bold)
        default: return .system(size: 26, weight: .bold, design: .rounded)
        }
    }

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
                    Text(artist).font(.subheadline).foregroundStyle(ink.opacity(PlayerInk.secondary))
                }
                .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(lines.enumerated()), id: \.offset) { Text($1).font(lyricFont).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            Text("LastWave").waveFont(.label).foregroundStyle(ink.opacity(PlayerInk.secondary))
        }
        .foregroundStyle(ink)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            switch style {
            case .gradient:
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            case .artwork:
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill().blur(radius: 40).overlay(Color.black.opacity(0.35))
                } else {
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            case .black:
                Color.black
            case .paper:
                Color(red: 0.97, green: 0.95, blue: 0.90)
            }
        }
        .clipped()
        // The picture looks the same whatever text size its maker uses.
        .dynamicTypeSize(.large)
    }
}
