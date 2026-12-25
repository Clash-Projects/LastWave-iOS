import SwiftUI
import UIKit

struct LyricsPanel: View {
    let track: Track

    @Environment(AppServices.self) private var services

    var body: some View {
        let provider = services.lyrics
        let song = track
        LoadingView(load: { try await provider.lyrics(for: song) }) { lyrics in
            if let lyrics, !lyrics.lines.isEmpty {
                LyricsList(track: song, lyrics: lyrics)
            } else {
                ContentUnavailableView("No Lyrics for This Song", systemImage: "quote.bubble")
            }
        }
        .id(track.id)
        .onChange(of: services.player.isPlaying, initial: true) { _, isPlaying in
            UIApplication.shared.isIdleTimerDisabled = isPlaying
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

private struct LyricsList: View {
    private let track: Track
    private let lines: [LyricLine]
    private let source: String
    private let isTimed: Bool

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Navigator.self) private var navigator
    @State private var translation = LyricsTranslation()
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var current = LyricsTiming.Current()
    @State private var isFollowing = true
    /// When a hand scroll came to rest.
    @State private var restedAt: Date?

    init(track: Track, lyrics: Lyrics) {
        self.track = track
        isTimed = lyrics.sync != .none
        lines = isTimed ? LyricsTiming.addingInterludes(to: lyrics.lines) : lyrics.lines
        source = lyrics.source
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let problem = translation.problem {
                            Text(problem).font(.footnote).foregroundStyle(Color.primary.opacity(PlayerInk.secondary)).padding(.bottom, 12)
                        }
                        ForEach(lines) { line in
                            row(for: line, scroller: scroller).id(line.id)
                        }
                        if !source.isEmpty {
                            Text("Lyrics from \(source)")
                                .font(.footnote)
                                .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                                .padding(.top, 24)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.margin)
                    // Room for the first and last lines to rest where every other line does.
                    .padding(.top, isTimed ? proxy.size.height * 0.3 : 12)
                    .padding(.bottom, isTimed ? proxy.size.height * 0.7 : 24)
                }
                .scrollIndicators(.hidden)
                .background { if isTimed { LyricsClock(lines: lines, current: $current) } }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                    }
                }
                .onChange(of: current.focus) { old, _ in follow(with: scroller, animated: old != nil) }
                .onChange(of: proxy.size.height) { follow(with: scroller, animated: false) }
                .onHandScroll { isMoving in
                    if isMoving {
                        isFollowing = false
                        restedAt = nil
                    } else if !isFollowing {
                        restedAt = .now
                    }
                }
                .task(id: restedAt) {
                    guard restedAt != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
                    resume(with: scroller)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) { tools }
        .translating(lines, isOn: services.settings.translatesLyrics, into: $translation)
        .sheet(isPresented: Binding { navigator.sharesLyrics } set: { navigator.sharesLyrics = $0 }) {
            LyricShareView(track: track, lines: lines.filter { !$0.text.isEmpty }, firstChoice: current.focus.flatMap { focus in
                lines.first { $0.id == focus && !$0.text.isEmpty }?.id
            })
        }
    }

    private var tools: some View {
        let isTranslating = services.settings.translatesLyrics
        return HStack(spacing: 8) {
            if LyricsTranslation.isSupported {
                Button("Translate", systemImage: "translate") { services.settings.translatesLyrics.toggle() }
                    .buttonStyle(WaveCircleStyle(isProminent: isTranslating))
                    .accessibilityAddTraits(isTranslating ? .isSelected : [])
            }
            Button("Share Lyrics", systemImage: "square.and.arrow.up") { navigator.sharesLyrics = true }
                .buttonStyle(WaveCircleStyle())
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.bottom, 8)
    }

    private func row(for line: LyricLine, scroller: ScrollViewProxy) -> some View {
        let distance = isTimed && isFollowing && contrast == .standard ? abs(line.id - (current.focus ?? 0)) : 0
        return LyricRow(line: line, translation: translation.lines[line.id], isTimed: isTimed, isLit: !isTimed || current.lit.contains(line.id)) {
            services.player.seek(to: line.start)
            resume(with: scroller)
        }
        .blur(radius: min(2, max(0, Double(distance - 1)) * 0.5))
    }

    private func resume(with scroller: ScrollViewProxy) {
        restedAt = nil
        isFollowing = true
        follow(with: scroller, animated: true)
    }

    private func follow(with scroller: ScrollViewProxy, animated: Bool) {
        guard isFollowing, let focus = current.focus else { return }
        withAnimation(animated && !reduceMotion ? .smooth(duration: 0.5) : nil) {
            scroller.scrollTo(focus, anchor: UnitPoint(x: 0.5, y: 0.3))
        }
    }
}

/// Works out the current lines by itself, so the list redraws only when they change.
private struct LyricsClock: View {
    let lines: [LyricLine]
    @Binding var current: LyricsTiming.Current

    @Environment(AppServices.self) private var services

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !services.player.isPlaying)) { context in
            Color.clear.onChange(of: LyricsTiming.current(in: lines, at: services.player.livePosition(at: context.date)), initial: true) { _, now in
                withAnimation(.smooth(duration: 0.5)) { current = now }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LyricRow: View {
    let line: LyricLine
    let translation: String?
    let isTimed: Bool
    let isLit: Bool
    let action: () -> Void

    @Environment(AppServices.self) private var services

    var body: some View {
        let isDuet = line.role == .duet
        if line.text.isEmpty {
            if isLit, isTimed {
                Interlude(line: line).transition(.opacity)
            } else {
                Color.clear.frame(height: 0)
            }
        } else if isTimed {
            Button(action: action) { content(isDuet: isDuet) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isLit ? .isSelected : [])
        } else {
            content(isDuet: isDuet)
        }
    }

    private func content(isDuet: Bool) -> some View {
        VStack(alignment: isDuet ? .trailing : .leading, spacing: 4) {
            LyricText(line: line, isLit: isLit)
                .waveFont(line.role == .background ? .section : .title)
            if services.settings.showRomanizedLyrics, let romanized = line.romanized, !romanized.isEmpty {
                Text(romanized)
                    .font(.body)
                    .foregroundStyle(Color.primary.opacity(isLit ? PlayerInk.secondary : PlayerInk.otherLyric))
            }
            if let translation, translation != line.text {
                Text(translation)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.primary.opacity(isLit ? PlayerInk.secondary : PlayerInk.otherLyric))
            }
        }
        .multilineTextAlignment(isDuet ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: isDuet ? .trailing : .leading)
        // Half of the 24 pt between lines on each side, so that the gaps are tappable too.
        .padding(.vertical, 12)
        .contentShape(.rect)
    }
}

/// Only the lit line of word-timed lyrics runs its timeline; every other line is still.
private struct LyricText: View {
    let line: LyricLine
    let isLit: Bool

    @Environment(AppServices.self) private var services

    var body: some View {
        let sweeps = isLit && !line.words.isEmpty
        TimelineView(.animation(paused: !(sweeps && services.player.isPlaying))) { context in
            let fills = sweeps ? fills(at: context.date) : []
            if #available(iOS 18, *) {
                text { $0.customAttribute(LyricWordIndex(value: $1)) }
                    .textRenderer(LyricRenderer(fills: fills, unsung: isLit ? PlayerInk.unsungWord : PlayerInk.otherLyric, sung: isLit ? 1 : 0))
            } else {
                // Whole words light up instead of being swept.
                text { word, index in
                    let fill = fills.indices.contains(index) ? fills[index] : 1
                    return word.foregroundStyle(Color.primary.opacity(isLit ? PlayerInk.unsungWord + (1 - PlayerInk.unsungWord) * fill : PlayerInk.otherLyric))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
    }

    private func text(_ style: (Text, Int) -> Text) -> Text {
        guard !line.words.isEmpty else { return style(Text(line.text), 0) }
        return line.words.enumerated().reduce(Text(verbatim: "")) { text, item in
            let word = style(Text(verbatim: item.element.text), item.offset)
            return text + Text(verbatim: item.offset == 0 || item.element.joinsPrevious ? "" : " ") + word
        }
    }

    private func fills(at date: Date) -> [Double] {
        let time = services.player.livePosition(at: date)
        return line.words.map { LyricsTiming.fill(from: $0.start, to: $0.end, at: time) }
    }
}

@available(iOS 18, *)
private struct LyricWordIndex: TextAttribute {
    let value: Int
}

/// Draws each word dimmed, then its sung part on top at full strength with a soft edge.
@available(iOS 18, *)
private struct LyricRenderer: TextRenderer {
    /// Sung part of each word; words without an entry count as sung.
    let fills: [Double]
    var unsung: Double
    /// Strength of the sung layer, so that a line fades in and out as a whole.
    var sung: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(unsung, sung) }
        set { (unsung, sung) = (newValue.first, newValue.second) }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let edge: CGFloat = 12
        for line in layout {
            // A word can be drawn in several runs, for example around an emoji; the sweep crosses them as one.
            var bounds: [Int: CGRect] = [:]
            for run in line {
                guard let word = run[LyricWordIndex.self]?.value else { continue }
                let rect = run.typographicBounds.rect
                bounds[word] = bounds[word]?.union(rect) ?? rect
            }
            for run in line {
                var dimmed = context
                dimmed.opacity *= unsung
                dimmed.draw(run)

                var lit = context
                lit.opacity *= sung
                if let word = run[LyricWordIndex.self]?.value, fills.indices.contains(word), fills[word] < 1, let rect = bounds[word] {
                    guard fills[word] > 0 else { continue }
                    let reach = (rect.width + edge) * fills[word]
                    let isReversed = run.layoutDirection == .rightToLeft
                    let end = isReversed ? rect.maxX - reach : rect.minX + reach
                    let start = isReversed ? end + edge : end - edge
                    lit.clipToLayer { mask in
                        mask.fill(
                            Path(rect.insetBy(dx: -edge, dy: -edge)),
                            with: .linearGradient(Gradient(colors: [.white, .clear]), startPoint: CGPoint(x: start, y: 0), endPoint: CGPoint(x: end, y: 0))
                        )
                    }
                }
                lit.draw(run)
            }
        }
    }
}

/// Three dots that light up one after another until the singing starts again.
private struct Interlude: View {
    let line: LyricLine

    @Environment(AppServices.self) private var services

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !services.player.isPlaying)) { context in
            let progress = LyricsTiming.fill(from: line.start, to: line.end, at: services.player.livePosition(at: context.date))
            HStack(spacing: 8) {
                ForEach(0..<3) { dot in
                    Circle()
                        .fill(Color.primary.opacity(0.35 + 0.65 * min(1, max(0, progress * 3 - Double(dot)))))
                        .frame(width: 12, height: 12)
                }
            }
        }
        .padding(.vertical, 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Instrumental")
    }
}
