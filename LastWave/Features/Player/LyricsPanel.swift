import SwiftUI
import UIKit

struct LyricsPanel: View {
    let track: Track

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var shown: Lyrics?
    @State private var reading = LyricsReading()
    /// Goes up when other lyrics were chosen.
    @State private var revision = 0

    var body: some View {
        let provider = services.lyrics
        let song = track
        LoadingView(load: { try await provider.lyrics(for: song) }) { lyrics in
            Group {
                if let lyrics, !lyrics.lines.isEmpty {
                    LyricsList(track: song, lyrics: lyrics, reading: $reading)
                } else {
                    ContentUnavailableView {
                        Label("No Lyrics for This Song", systemImage: "quote.bubble")
                    } description: {
                        Text("Another source may have them.")
                    } actions: {
                        Button("Choose a Source") { navigator.showsLyricsOptions = true }.secondaryAction()
                    }
                }
            }
            .onAppear { shown = lyrics }
        }
        .id("\(track.id)|\(revision)|\(services.settings.lyricsProviderMode.rawValue)|\(services.settings.lyricsProviderOrder.map(\.rawValue).joined(separator: ","))|\(services.settings.lyricsDisabledProviders.map(\.rawValue).joined(separator: ","))")
        .onChange(of: track.id) { clear() }
        .sheet(isPresented: Binding { navigator.showsLyricsOptions } set: { navigator.showsLyricsOptions = $0 }) {
            LyricsOptionsView(track: track, shown: shown, reading: reading) { lyrics in
                Task {
                    await provider.choose(lyrics, for: song)
                    clear()
                    revision += 1
                }
            }
        }
        .onChange(of: services.player.isPlaying, initial: true) { _, isPlaying in
            UIApplication.shared.isIdleTimerDisabled = isPlaying
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func clear() {
        shown = nil
        reading = LyricsReading()
    }
}

private struct LyricsList: View {
    private let track: Track
    private let lines: [LyricLine]
    private let source: String
    private let isTimed: Bool
    @Binding private var reading: LyricsReading

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Navigator.self) private var navigator
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var current = LyricsTiming.Current()
    @State private var isFollowing = true
    /// When a hand scroll came to rest.
    @State private var restedAt: Date?

    init(track: Track, lyrics: Lyrics, reading: Binding<LyricsReading>) {
        _reading = reading
        self.track = track
        isTimed = lyrics.sync != .none
        lines = isTimed ? LyricsTiming.addingInterludes(to: lyrics.lines) : lyrics.lines
        source = lyrics.source
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: services.settings.lyricsAlignment == .center ? .center : .leading, spacing: 0) {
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
                    .frame(maxWidth: .infinity, alignment: services.settings.lyricsAlignment == .center ? .center : .leading)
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
        .task(id: services.settings.showRomanizedLyrics) { await romanize() }
        .task(id: services.settings.translatesLyrics ? LyricsLanguage.target(services.settings.lyricsLanguage) : nil) { await translate() }
        .sheet(isPresented: Binding { navigator.sharesLyrics } set: { navigator.sharesLyrics = $0 }) {
            LyricShareView(track: track, lines: lines.filter { !$0.text.isEmpty }, firstChoice: current.focus.flatMap { focus in
                lines.first { $0.id == focus && !$0.text.isEmpty }?.id
            })
        }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            Button("Lyrics Options", systemImage: "slider.horizontal.3") { navigator.showsLyricsOptions = true }
                .buttonStyle(WaveCircleStyle(isGlass: true))
            Button("Share Lyrics", systemImage: "square.and.arrow.up") { navigator.sharesLyrics = true }
                .buttonStyle(WaveCircleStyle(isGlass: true))
        }
        .glassGroup()
        .padding(.horizontal, Metrics.margin)
        .padding(.bottom, 8)
    }

    private func romanize() async {
        reading.romanized = [:]
        reading.romanizedNote = nil
        guard services.settings.showRomanizedLyrics else { return }
        do {
            reading.romanized = try await services.lyrics.romanize(lines)
            if reading.romanized.isEmpty, lines.allSatisfy({ $0.romanized == nil }) {
                reading.romanizedNote = "These lyrics are already in Latin letters."
            }
        } catch {
            if !Task.isCancelled { reading.romanizedNote = "These lyrics couldn’t be romanized just now." }
        }
    }

    private func translate() async {
        reading.translated = [:]
        reading.translatedNote = nil
        guard services.settings.translatesLyrics else { return }
        do {
            reading.translated = try await services.lyrics.translate(lines, to: LyricsLanguage.target(services.settings.lyricsLanguage))
        } catch LastWaveError.notFound(let reason) {
            reading.translatedNote = reason
        } catch {
            if !Task.isCancelled { reading.translatedNote = "These lyrics couldn’t be translated just now." }
        }
    }

    private func row(for line: LyricLine, scroller: ScrollViewProxy) -> some View {
        let style = services.settings.lyricsStyle
        let distance = style != .old && style != .karaoke && isTimed && isFollowing && contrast == .standard ? abs(line.id - (current.focus ?? 0)) : 0
        return LyricRow(
            line: line, romanized: services.settings.showRomanizedLyrics ? line.romanized ?? reading.romanized[line.id] : nil,
            translation: reading.translated[line.id], isTimed: isTimed, isLit: !isTimed || current.lit.contains(line.id),
            style: style, alignment: services.settings.lyricsAlignment,
            translationTogether: services.settings.lyricsTranslationTogether
        ) {
            services.player.seek(to: line.start)
            resume(with: scroller)
        }
        .blur(radius: style == .spotlight ? min(5, max(0, Double(distance - 1)) * 1.6) : min(3, max(0, Double(distance - 1)) * 0.8))
        .modifier(TrailingBehind(focus: current.focus, lines: style != .old && style != .karaoke && isTimed && isFollowing && !reduceMotion ? line.id - (current.focus ?? 0) : 0))
    }

    private func resume(with scroller: ScrollViewProxy) {
        restedAt = nil
        isFollowing = true
        follow(with: scroller, animated: true)
    }

    private func follow(with scroller: ScrollViewProxy, animated: Bool) {
        guard isFollowing, let focus = current.focus else { return }
        withAnimation(animated && !reduceMotion ? .spring(duration: 0.65, bounce: 0.12) : nil) {
            scroller.scrollTo(focus, anchor: UnitPoint(x: 0.5, y: 0.3))
        }
    }
}

/// Lines further down follow the scrolling a little later, so that the page moves like a wave and not like a board.
private struct TrailingBehind: ViewModifier {
    let focus: Int?
    /// How many lines below the current one.
    let lines: Int

    func body(content: Content) -> some View {
        let lag = CGFloat(min(6, max(0, lines))) * 7
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: focus) { row, offset in
            row.offset(y: offset)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(lag, duration: 0.2)
                SpringKeyframe(0, duration: 0.6, spring: .smooth)
            }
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
            Color.clear.onChange(of: LyricsTiming.current(in: lines, at: services.player.livePosition(at: context.date), lead: 0.42), initial: true) { _, now in
                withAnimation(.smooth(duration: 0.55)) { current = now }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LyricRow: View {
    let line: LyricLine
    let romanized: String?
    let translation: String?
    let isTimed: Bool
    let isLit: Bool
    var style: LyricsStyle = .wave
    var alignment: LyricsAlignment = .auto
    var translationTogether = true
    let action: () -> Void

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

    @Environment(AppServices.self) private var services

    private var lyricFont: Font {
        services.settings.lyricsFont.font(size: line.role == .background ? 20 : isTimed ? 34 : 22)
    }

    private var scale: CGFloat {
        switch style {
        case .old, .karaoke: 1
        case .pulse: isLit ? 1.04 : 0.9
        case .spotlight: isLit ? 1 : 0.82
        default: isLit ? 1 : 0.88
        }
    }

    private func content(isDuet: Bool) -> some View {
        let centered = alignment == .center
        let side: HorizontalAlignment = centered ? .center : isDuet ? .trailing : .leading
        let frame: Alignment = centered ? .center : isDuet ? .trailing : .leading
        // Translation alone replaces the original (and its word sweep);
        // together keeps original, romanization and translation stacked.
        let translationOnly = !translationTogether && translation != nil
        return VStack(alignment: side, spacing: 4) {
            if translationOnly, let translation {
                Text(translation)
                    .font(lyricFont)
                    .foregroundStyle(Color.primary.opacity(isLit ? 1 : PlayerInk.otherLyric))
            } else {
                LyricText(line: line, isLit: isLit, style: style)
                    .font(lyricFont)
                if let romanized, !romanized.isEmpty {
                    Text(romanized)
                        .font(.body)
                        .foregroundStyle(Color.primary.opacity(isLit ? PlayerInk.secondary : PlayerInk.otherLyric))
                }
                if let translation {
                    Text(translation)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary.opacity(isLit ? PlayerInk.secondary : PlayerInk.otherLyric))
                }
            }
        }
        .multilineTextAlignment(centered ? .center : isDuet ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: frame)
        .scaleEffect(scale, anchor: centered ? .center : isDuet ? .trailing : .leading)
        // Half of the 24 pt between lines on each side, so that the gaps are tappable too.
        .padding(.vertical, 12)
        .contentShape(.rect)
    }
}

/// Only a lit line runs its timeline; every other line is still.
private struct LyricText: View {
    let line: LyricLine
    let isLit: Bool
    var style: LyricsStyle = .wave

    @Environment(AppServices.self) private var services
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var lift: CGFloat = 4

    init(line: LyricLine, isLit: Bool, style: LyricsStyle = .wave) {
        self.line = line
        self.isLit = isLit
        self.style = style
        words = LyricsTiming.sweep(of: line)
        movesLetters = LyricsTiming.lettersStandAlone(in: line.text)
    }

    private let words: [LyricWord]
    private let movesLetters: Bool

    private var liftAmount: CGFloat {
        guard movesLetters else { return 0 }
        return switch style {
        case .wave, .spotlight: lift
        case .bounce: lift * 2
        case .halo, .pulse: lift / 2
        case .old, .karaoke: 0
        }
    }

    private var glowAmount: Double { switch style { case .old, .karaoke: 0; case .halo, .pulse: scheme == .dark ? 1.4 : 0.6; default: scheme == .dark ? 0.7 : 0.25 } }
    var body: some View {
        // Unsynced lyrics have no times at all.
        let sweeps = isLit && line.end > line.start
        TimelineView(.animation(paused: !(sweeps && services.player.isPlaying))) { context in
            let time = sweeps ? services.player.livePosition(at: context.date) : 0
            let fills = sweeps ? words.map { LyricsTiming.fill(from: $0.start, to: $0.end, at: time) } : []
            if #available(iOS 18, *) {
                text { $0.customAttribute(LyricWordIndex(value: $1)) }
                    .textRenderer(LyricRenderer(
                        fills: fills,
                        swells: sweeps && !reduceMotion && style != .old && style != .karaoke ? words.map { LyricsTiming.swell(from: $0.start, to: $0.end, at: time) } : [],
                        lift: liftAmount,
                        glow: glowAmount,
                        unsung: isLit ? (style == .karaoke ? 0.18 : PlayerInk.unsungWord) : PlayerInk.otherLyric, sung: isLit ? 1 : 0
                    ))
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
        guard !words.isEmpty else { return style(Text(line.text), 0) }
        return words.enumerated().reduce(Text(verbatim: "")) { text, item in
            let word = style(Text(verbatim: item.element.text), item.offset)
            return text + Text(verbatim: item.offset == 0 || item.element.joinsPrevious ? "" : " ") + word
        }
    }
}

@available(iOS 18, *)
private struct LyricWordIndex: TextAttribute {
    let value: Int
}

/// Draws each word dimmed, then its sung part on top at full strength with a soft edge. A wave runs through the letters where the singing is.
@available(iOS 18, *)
private struct LyricRenderer: TextRenderer {
    /// Sung part of each word; words without an entry count as sung.
    let fills: [Double]
    /// How strongly each word moves its letters; empty for still text.
    let swells: [Double]
    /// Height of the wave; 0 keeps the letters in place and leaves only the glow.
    let lift: CGFloat
    let glow: Double
    var unsung: Double
    /// Strength of the sung layer, so that a line fades in and out as a whole.
    var sung: Double

    private static let edge: CGFloat = 14

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(unsung, sung) }
        set { (unsung, sung) = (newValue.first, newValue.second) }
    }

    /// Room for lifted letters and their glow.
    var displayPadding: EdgeInsets { EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // With `displayPadding`, iOS moves text that is aligned to the right by that much too far. The widest line always starts at 0.
        var context = context
        context.translateBy(x: -(layout.map(\.typographicBounds.rect.minX).min() ?? 0), y: 0)
        for line in layout { draw(line, in: context) }
    }

    private func draw(_ line: Text.Layout.Line, in context: GraphicsContext) {
        // A word can be drawn in several runs, for example around an emoji; the sweep crosses them as one.
        var bounds: [Int: CGRect] = [:]
        var reversed: Set<Int> = []
        for run in line {
            guard let word = run[LyricWordIndex.self]?.value else { continue }
            let rect = run.typographicBounds.rect
            bounds[word] = bounds[word]?.union(rect) ?? rect
            if run.layoutDirection == .rightToLeft { reversed.insert(word) }
        }
        // Where the singing is, and how strongly it moves. Two words overlap while the wave passes from one to the next.
        let crests: [(x: CGFloat, strength: Double)] = bounds.compactMap { word, rect in
            guard swells.indices.contains(word), swells[word] > 0.01 else { return nil }
            let way: CGFloat = rect.width * fills[word]
            return (reversed.contains(word) ? rect.maxX - way : rect.minX + way, swells[word])
        }
        for run in line {
            let word = run[LyricWordIndex.self]?.value
            var lit = context
            lit.opacity *= sung
            var isSung = true
            if let word, fills.indices.contains(word), fills[word] < 1, let rect = bounds[word] {
                isSung = fills[word] > 0
                if isSung { clip(&lit, to: rect, fill: fills[word], isReversed: reversed.contains(word)) }
            }
            var dimmed = context
            dimmed.opacity *= unsung

            let area = run.typographicBounds.rect
            let reach = max(1, area.height * 0.9)
            guard crests.contains(where: { $0.x > area.minX - reach && $0.x < area.maxX + reach }) else {
                dimmed.draw(run)
                if isSung { lit.draw(run) }
                continue
            }
            for letter in run {
                let rect = letter.typographicBounds.rect
                let height: Double = crests.reduce(0) { max($0, LyricsTiming.wave(at: Double((rect.midX - $1.x) / reach)) * $1.strength) }
                if lift > 0 {
                    move(dimmed, of: rect, by: height) { $0.draw(letter) }
                } else {
                    dimmed.draw(letter)
                }
                guard isSung else { continue }
                var lit = lit
                if height > 0.05 { lit.addFilter(.shadow(color: .primary.opacity(glow * height), radius: 9)) }
                move(lit, of: rect, by: lift > 0 ? height : 0) { $0.draw(letter) }
            }
        }
    }

    private func move(_ context: GraphicsContext, of rect: CGRect, by height: Double, draw: (GraphicsContext) -> Void) {
        var moved = context
        let scale = 1 + 0.07 * height
        moved.translateBy(x: rect.midX, y: rect.maxY - lift * height)
        moved.scaleBy(x: scale, y: scale)
        moved.translateBy(x: -rect.midX, y: -rect.maxY)
        draw(moved)
    }

    private func clip(_ context: inout GraphicsContext, to rect: CGRect, fill: Double, isReversed: Bool) {
        let edge = Self.edge
        let reach = (rect.width + edge) * fill
        let end = isReversed ? rect.maxX - reach : rect.minX + reach
        let start = isReversed ? end + edge : end - edge
        context.clipToLayer { mask in
            mask.fill(
                Path(rect.insetBy(dx: -edge, dy: -edge)),
                with: .linearGradient(Gradient(colors: [.white, .clear]), startPoint: CGPoint(x: start, y: 0), endPoint: CGPoint(x: end, y: 0))
            )
        }
    }
}

/// Three dots that breathe and light up one after another. They swell and vanish as the singing starts again.
private struct Interlude: View {
    let line: LyricLine

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !services.player.isPlaying)) { context in
            let time = services.player.livePosition(at: context.date)
            let progress = LyricsTiming.fill(from: line.start, to: line.end, at: time)
            let leaving = LyricsTiming.eased((time - line.end + 0.7) / 0.7)
            HStack(spacing: 10) {
                ForEach(0..<3) { dot in
                    let light = min(1, max(0, progress * 3 - Double(dot)))
                    Circle()
                        .fill(Color.primary.opacity(0.3 + 0.7 * light))
                        .frame(width: 15, height: 15)
                        .scaleEffect(reduceMotion ? 1 : 0.8 + 0.2 * light + 0.12 * sin(time * 2.4 - Double(dot) * 0.7))
                }
            }
            .scaleEffect(reduceMotion ? 1 : 1 + 0.35 * sin(leaving * .pi) - leaving * 0.6, anchor: .leading)
            .opacity(1 - leaving)
        }
        .padding(.vertical, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Instrumental")
    }
}

/// Slow light behind the lyrics. Its colours are the player's own background, so the text stays as readable as without it.
struct LyricsGlow: View {
    let colors: [Color]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAway = false

    var body: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height)
            ZStack {
                colors[2]
                light(colors[1], side: side * 1.1)
                    .offset(x: side * (isAway ? 0.3 : -0.35), y: side * (isAway ? 0.35 : 0.1))
                    .animation(drift(17), value: isAway)
                light(colors[0], side: side * 1.2)
                    .offset(x: side * (isAway ? -0.25 : 0.2), y: side * (isAway ? 0 : -0.35))
                    .animation(drift(11), value: isAway)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .onAppear { if !reduceMotion { isAway = true } }
        .accessibilityHidden(true)
    }

    private func light(_ color: Color, side: CGFloat) -> some View {
        RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: side / 2).frame(width: side, height: side)
    }

    private func drift(_ seconds: Double) -> Animation { .easeInOut(duration: seconds).repeatForever(autoreverses: true) }
}

/// Spotify-style: the one line being sung, bare on the player itself —
/// no card, no background, no lyrics button. Small, left aligned, sitting
/// just above the song name, and tracked word for word against the audio:
/// each word lights up as it is sung and the rest stay dim. Tapping the
/// line itself opens the full lyrics panel.
struct CurrentLyricLine: View {
    let track: Track
    /// Over full-screen artwork the bare text needs a shadow to stay
    /// readable; on the player's own background it blends in without one.
    var shadowed = false

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lines: [LyricLine] = []

    var body: some View {
        // Always in the hierarchy at its reserved height, so the fetch
        // task runs the moment the player opens and the title below never
        // moves when the line arrives. Nothing shows while loading: no
        // spinner, no "Lyrics" label, no button chrome.
        ZStack(alignment: .bottomLeading) {
            Color.clear
            if !lines.isEmpty { line }
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .bottomLeading)
        .contentShape(.rect)
        .onTapGesture {
            guard !lines.isEmpty else { return }
            withAnimation(reduceMotion ? nil : .smooth) { navigator.nowPlayingPanel = .lyrics }
        }
        .task(id: "\(track.id)|\(services.settings.lyricsProviderMode.rawValue)|\(services.settings.lyricsProviderOrder.map(\.rawValue).joined(separator: ","))|\(services.settings.lyricsDisabledProviders.map(\.rawValue).joined(separator: ","))") { await load() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lines.isEmpty ? "" : "Lyrics")
        .accessibilityHint("Opens the full lyrics")
        .accessibilityHidden(lines.isEmpty)
    }

    private var miniFont: Font {
        let choice = services.settings.miniLyricFont
        return choice.font(size: choice.fontName == nil ? 15 : 19, weight: .semibold)
    }

    private var line: some View {
        // Frame-rate clock: word tracking has to move with the audio, not
        // tick four times a second like the old card did.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !services.player.isPlaying)) { context in
            let time = services.player.livePosition(at: context.date)
            let focus = LyricsTiming.current(in: lines, at: time).focus
            // Before the first line, the upcoming line shows, all dim.
            let current = focus.flatMap { id in lines.first { $0.id == id } } ?? lines.first
            if let current {
                words(of: current, at: time, upcoming: focus == nil)
                    .font(miniFont)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: shadowed ? .black.opacity(0.55) : .clear, radius: 6, y: 1)
                    .id(current.id)
                    .transition(.push(from: .bottom).combined(with: .opacity))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: current.id)
            }
        }
    }

    /// The line as one text, word by word: sung words at full strength,
    /// the word being sung filling in across its own span, words still to
    /// come dim. Real word/syllable times when the source sent them;
    /// otherwise the words are spread over the line's full span, weighted
    /// by length, so the highlight still walks the line as it is sung.
    private func words(of line: LyricLine, at time: TimeInterval, upcoming: Bool) -> Text {
        let pieces = line.words.isEmpty ? Self.distributed(line) : line.words
        guard !pieces.isEmpty else {
            return Text(verbatim: line.text).foregroundStyle(Color.primary.opacity(upcoming ? 0.4 : 1))
        }
        return pieces.enumerated().reduce(Text(verbatim: "")) { text, item in
            let word = item.element
            let fill = upcoming ? 0 : LyricsTiming.fill(from: word.start, to: word.end, at: time)
            let strength = 0.38 + 0.62 * fill
            let piece = Text(verbatim: word.text)
                .foregroundStyle(Color.primary.opacity(strength))
            return text + Text(verbatim: item.offset == 0 || word.joinsPrevious ? "" : " ") + piece
        }
    }

    /// Words spread over the whole line, longer words taking longer —
    /// the fallback when a source only timed the line, not its words.
    private static func distributed(_ line: LyricLine) -> [LyricWord] {
        let pieces = line.text.split(separator: " ")
        let letters = max(1, pieces.reduce(0) { $0 + $1.count })
        let span = max(0.1, line.end - line.start)
        var start = line.start
        return pieces.map { piece in
            let end = start + span * Double(piece.count) / Double(letters)
            defer { start = end }
            return LyricWord(text: String(piece), start: start, end: end)
        }
    }

    private func load() async {
        lines = []
        var fallback: [LyricLine] = []
        var fallbackTimed = false
        var chosen = false
        if let found = try? await services.lyrics.lyrics(for: track), !found.lines.isEmpty {
            chosen = found.isChosen
            if found.sync == .word {
                lines = found.lines.filter { !$0.text.isEmpty }
                return
            }
            fallbackTimed = found.sync == .line
            // Plain (untimed) lyrics cannot be tracked against the
            // audio, so they never appear on the player — no spreading
            // them over the song and guessing. Only timed lines show;
            // the hunt below can still find a timed source.
            if fallbackTimed {
                fallback = found.lines.filter { !$0.text.isEmpty }
                // Show what we have straight away; word times can still
                // replace it below without the line ever disappearing.
                lines = fallback
            }
        }
        // Word-for-word needs word times. Unless Boss picked a source by
        // hand, ask the word-timed sources and upgrade in place; the
        // line-timed fallback above keeps tracking (words spread over
        // each line) if none of them know the song.
        // A hand-picked source, or a custom provider order, is the
        // listener's word: no hunting past it for word timing.
        guard !chosen, services.settings.lyricsProviderMode == .auto else { return }
        for source in [LyricsSource.appleMusic, .betterLyrics, .lyricsPlus, .syllableSync, .youTubeMusic] {
            if Task.isCancelled { return }
            if let found = try? await services.lyrics.lyrics(for: track, from: source), !found.lines.isEmpty {
                if found.sync == .word {
                    lines = found.lines.filter { !$0.text.isEmpty }
                    return
                }
                if found.sync == .line, !fallbackTimed {
                    fallbackTimed = true
                    fallback = found.lines.filter { !$0.text.isEmpty }
                    lines = fallback
                }
            }
            // A timed fallback is already on screen; only keep hunting
            // through every source when there is nothing timed at all.
            if fallbackTimed, source == .betterLyrics { return }
        }
    }
}
