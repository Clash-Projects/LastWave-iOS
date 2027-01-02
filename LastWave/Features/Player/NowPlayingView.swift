import CoreMotion
import SwiftUI

struct NowPlayingView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var palette: ArtworkPalette?
    @State private var canvas: CanvasLoop?
    /// The loop shows its first picture.
    @State private var isCanvasReady = false
    /// Brief pill naming the gesture that just fired.
    @State private var gestureNote: String?
    @State private var gestureCount = 0
    @State private var motion = CMMotionManager()
    @State private var lastShake = Date.distantPast

    /// Room the controls need under a cover as wide as the screen; with less, the cover becomes a card.
    private static let controlsHeight: CGFloat = 420

    var body: some View {
        let track = services.player.current
        let palette = palette ?? ArtworkPalette.cached(track?.artworkURL) ?? .neutral
        let fillsScreen = canvas?.isTall == true && horizontalSizeClass != .regular && navigator.nowPlayingPanel == nil
        GeometryReader { proxy in
            let isWide = horizontalSizeClass == .regular || proxy.size.width > proxy.size.height
            let panel = isWide ? nil : navigator.nowPlayingPanel
            let top = proxy.safeAreaInsets.top
            let isBleeding = false
            let isFrameless = services.settings.framelessPlayer && panel == nil && !isWide && track != nil
            VStack(spacing: 0) {
                TopButtons(track: track).zIndex(1)
                if let track, isFrameless {
                    framelessColumn(for: track)
                } else if let track {
                    HStack(spacing: Metrics.margin) {
                        column(
                            for: track, panel: panel, isWide: isWide, size: proxy.size,
                            bleed: isBleeding ? CGSize(width: proxy.size.width, height: top + TopButtons.height) : nil,
                            hidesCover: fillsScreen && isCanvasReady
                        )
                        .frame(maxWidth: isWide ? min(560, proxy.size.height * 0.55) : .infinity)
                        if isWide, let panel = navigator.nowPlayingPanel {
                            PlayerPanel(panel: panel, track: track)
                                .frame(maxWidth: .infinity)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, isWide ? Metrics.margin : 0)
                }
            }
        }
        .background {
            let colors = palette.background(for: scheme).map { Color($0) }
            let style = services.settings.playerBackground
            Group {
                if services.settings.framelessPlayer, navigator.nowPlayingPanel == nil, horizontalSizeClass != .regular, let track {
                    FramelessArtwork(track: track)
                } else if style == .black {
                    (scheme == .dark ? Color.black : Color.white)
                } else {
                    LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                }
            }
                .overlay {
                    if style == .artwork, !services.settings.framelessPlayer {
                        FrostedCover(
                            url: track?.artworkURL,
                            animated: canvas == nil && services.settings.showsCanvas && services.settings.canvasMotion && !reduceMotion
                        )
                    }
                }
                .overlay { if navigator.nowPlayingPanel == .lyrics { LyricsGlow(colors: colors).transition(.opacity) } }
                .overlay {
                    if services.settings.framelessPlayer, navigator.nowPlayingPanel == nil, horizontalSizeClass != .regular, track != nil, canvas != nil {
                        // Frameless means Canvas: a real loop, square or tall,
                        // fills the whole screen over the artwork.
                        framelessCanvas()
                    } else if fillsScreen {
                        tallCanvas(over: palette)
                    }
                }
                .ignoresSafeArea()
                .animation(.smooth(duration: 0.8), value: palette)
        }
        .statusBarHidden(services.settings.hideStatusBarInPlayer || services.settings.hideStatusBar)
        .persistentSystemOverlays(services.settings.hideStatusBarInPlayer ? .hidden : .automatic)
        .task(id: canvasKey(for: track)) {
            canvas = nil
            isCanvasReady = false
            guard let track, services.settings.showsCanvas, !reduceMotion, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            let found = await services.canvases.canvas(for: track)
            if !Task.isCancelled { canvas = found }
        }
        .loadPalette(of: track?.artworkURL, into: $palette)
        .overlay(alignment: .top) {
            if let gestureNote {
                Label(gestureNote, systemImage: "hand.tap.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: .capsule)
                    .padding(.top, 64)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: gestureCount)
        .onAppear { startShakeWatch() }
        .onDisappear { motion.stopAccelerometerUpdates() }
        .accessibilityAction(.escape) { navigator.isNowPlayingOpen = false }
        .onChange(of: track == nil) { _, isEmpty in
            if isEmpty { navigator.isNowPlayingOpen = false }
        }
    }

    private func toggleLyrics() {
        guard services.settings.gesturePlayer else { return }
        let shows = navigator.nowPlayingPanel == .lyrics
        withAnimation(reduceMotion ? nil : .smooth) { navigator.nowPlayingPanel = shows ? nil : .lyrics }
        note(shows ? "Lyrics off" : "Lyrics")
    }

    private func note(_ text: String) {
        gestureCount += 1
        withAnimation(reduceMotion ? nil : .smooth) { gestureNote = text }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if gestureNote == text { withAnimation(reduceMotion ? nil : .smooth) { gestureNote = nil } }
        }
    }

    /// Shake toggles shuffle. Accelerometer only; no motion permission needed.
    private func startShakeWatch() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.1
        motion.startAccelerometerUpdates(to: .main) { data, _ in
            guard let a = data?.acceleration, services.settings.gesturePlayer else { return }
            let force = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            guard force > 2.4, Date.now.timeIntervalSince(lastShake) > 1.5 else { return }
            lastShake = .now
            let on = !services.player.isShuffled
            services.player.setShuffled(on)
            note(on ? "Shuffle on" : "Shuffle off")
        }
    }

    private func canvasKey(for track: Track?) -> String { "\(track?.id ?? "")|\(services.settings.showsCanvas)|\(reduceMotion)" }

    @ViewBuilder
    private func canvasView(fillsScreen: Bool = false) -> some View {
        if let canvas {
            CanvasView(canvas: canvas, isPlaying: services.player.isPlaying && scenePhase == .active, fillsScreen: fillsScreen) {
                withAnimation(.smooth(duration: 0.6)) { isCanvasReady = true }
            }
            .id(canvas)
            .opacity(isCanvasReady ? 1 : 0)
            .accessibilityHidden(true)
        }
    }

    /// The controls stay readable on any loop, since the lower half fades into the cover's own background.
    private func tallCanvas(over palette: ArtworkPalette) -> some View {
        let shade = Color(palette.background(for: scheme)[0])
        return canvasView().overlay {
            LinearGradient(
                stops: [
                    .init(color: shade.opacity(0.5), location: 0), .init(color: shade.opacity(0), location: 0.2),
                    .init(color: shade.opacity(0), location: 0.4), .init(color: shade.opacity(0.9), location: 0.66), .init(color: shade, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .opacity(isCanvasReady ? 1 : 0)
        }
    }

    /// Frameless Canvas: the loop is the whole screen, edge to edge, with
    /// only a gradient shade at the top and bottom so the floating title
    /// and controls stay readable. No card, no frame.
    private func framelessCanvas() -> some View {
        canvasView(fillsScreen: true).overlay {
            FramelessShade().opacity(isCanvasReady ? 1 : 0)
        }
    }

    /// `bleed` is the width of a cover that fills the top of the screen and how far up it reaches; nil shows it as a card, which shrinks to make room.
    private func column(
        for track: Track, panel: Navigator.NowPlayingPanel?, isWide: Bool, size: CGSize, bleed: CGSize?, hidesCover: Bool
    ) -> some View {
        let isCompact = panel != nil
        // One cover and one title in both layouts, so they glide between them.
        let layout = isCompact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 28))
        // Fixed artwork side for this screen: reserved up front so loading
        // (quality chip, canvas, failure text) can never resize the cover
        // and shove the controls up or down. Controls block below is
        // 20 + 38 + 8 + 72 + 4 + 28 + 8 + 44 + 12 bottom = 234, heading 64,
        // spacing 28, top buttons 48.
        let columnWidth = isWide ? min(560, size.height * 0.55) : size.width
        let lyricHeight: CGFloat = (!isCompact && panel == nil && services.settings.showsLyricLine) ? 46 : 0
        let artworkSide = max(160, min(columnWidth - Metrics.margin * 2, size.height - 48 - 234 - 64 - 28 - lyricHeight))
        return VStack(spacing: 0) {
            layout {
                Cover(url: track.artworkURL, isCompact: isCompact, bleed: bleed) {
                    if canvas?.isTall == false, !isCompact { canvasView() }
                }
                .frame(width: isCompact ? 64 : artworkSide, height: isCompact ? 64 : artworkSide)
                .opacity(hidesCover ? 0 : 1)
                .contentShape(.rect)
                .onTapGesture(count: 2) { toggleLyrics() }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 48)
                        .onEnded { value in
                            guard services.settings.gesturePlayer,
                                  abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                            if value.translation.width < 0 {
                                services.player.next()
                                note("Next")
                            } else {
                                services.player.previous()
                                note("Previous")
                            }
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onEnded { value in
                            guard services.settings.gesturePlayer,
                                  value.magnification < 0.8 || value.magnification > 1.25 else { return }
                            toggleLyrics()
                        }
                )
                VStack(alignment: .leading, spacing: 6) {
                    // Bare lyric line directly above the song name, left
                    // aligned with it, blending into the player — no card.
                    if !isCompact, panel == nil, services.settings.showsLyricLine {
                        CurrentLyricLine(track: track)
                    }
                    TrackHeading(track: track, isCompact: isCompact)
                        .frame(height: 64)
                }
            }
            .padding(.horizontal, Metrics.margin)
            .frame(height: isCompact ? 64 : artworkSide + 28 + 64 + lyricHeight)
            .layoutPriority(1)
            if let panel {
                PlayerPanel(panel: panel, track: track)
                    .frame(maxHeight: .infinity)
                    .padding(.top, 12)
                    .layoutPriority(1)
                    .transition(.opacity)
            }
            Group {
                // Fixed, not flexible: a flexible spacer absorbed every
                // height change while loading and moved the whole player.
                Spacer().frame(height: 20)
                SeekBar().frame(height: services.settings.statsForNerds ? 58 : 38)
                TransportRow()
                    .frame(height: 72)
                    .padding(.top, 8)
                if !services.settings.hideVolumeBar {
                    VolumeRow()
                        .frame(height: 28)
                        .padding(.top, 4)
                }
                BottomRow()
                    .frame(height: 44)
                    .padding(.top, 8)
            }
            .padding(.horizontal, Metrics.margin)
        }
        .padding(.bottom, 12)
    }
}

extension NowPlayingView {
    /// Frameless, like Canvas: the artwork (or a real Canvas loop) fills
    /// the entire screen edge to edge in the background, and the title,
    /// scrubber and controls float directly over it — no glass card, no
    /// rounded artwork frame, only the gradient shade behind them.
    fileprivate func framelessColumn(for track: Track) -> some View {
        ZStack {
            // Gestures live on this clear layer behind the controls, so
            // scrubbing the seek bar can never read as a swipe to skip.
            Color.clear
                .contentShape(.rect)
                .onTapGesture(count: 2) { toggleLyrics() }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 48)
                        .onEnded { value in
                            guard services.settings.gesturePlayer,
                                  abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                            if value.translation.width < 0 {
                                services.player.next()
                                note("Next")
                            } else {
                                services.player.previous()
                                note("Previous")
                            }
                        }
                )
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if services.settings.showsLyricLine {
                    CurrentLyricLine(track: track, shadowed: true)
                        .padding(.bottom, 6)
                }
                TrackHeading(track: track, isCompact: false)
                    .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
                    .frame(height: 64)
                Spacer().frame(height: 12)
                SeekBar().frame(height: services.settings.statsForNerds ? 58 : 38)
                TransportRow()
                    .frame(height: 72)
                    .padding(.top, 8)
                if !services.settings.hideVolumeBar {
                    VolumeRow()
                        .frame(height: 28)
                        .padding(.top, 4)
                }
                BottomRow()
                    .frame(height: 44)
                    .padding(.top, 8)
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 12)
            // White ink over artwork in either appearance; the shade does
            // the rest. No shadow on the whole column: it forced an
            // offscreen render of every control over the playing Canvas
            // on each seek-bar tick, and made the ... menu stutter.
            .environment(\.colorScheme, .dark)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The only thing between frameless artwork and its controls: a gradient
/// shade, darker at the very top (close button, status bar) and through
/// the bottom third where the title and controls float. The middle of
/// the artwork stays completely clear, like Canvas.
private struct FramelessShade: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.4), location: 0),
                .init(color: .clear, location: 0.18),
                .init(color: .clear, location: 0.45),
                .init(color: .black.opacity(0.55), location: 0.72),
                .init(color: .black.opacity(0.85), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The cover as Canvas: full screen, edge to edge, square corners,
/// cropped to fill rather than squeezed, under the gradient shade.
/// A real Canvas loop, when one exists, plays over this (see
/// `framelessCanvas`), so the artwork is what shows until it is ready
/// and whenever there is no loop.
private struct FramelessArtwork: View {
    let track: Track

    var body: some View {
        GeometryReader { proxy in
            Artwork(url: track.artworkURL, side: max(proxy.size.width, proxy.size.height), hasCorners: false, track: track)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .overlay { FramelessShade() }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Over the cover's top corners, or above the header of a panel.
private struct TopButtons: View {
    static let height: CGFloat = 48

    let track: Track?

    @Environment(Navigator.self) private var navigator
    @Environment(AppServices.self) private var services

    var body: some View {
        ZStack {
            if !services.settings.hidePlayerHandle {
                Capsule().fill(Color.primary.opacity(0.35)).frame(width: 36, height: 5)
            }
            HStack {
                Button("Close Player", systemImage: "chevron.down") { navigator.isNowPlayingOpen = false }
                    .buttonStyle(WaveCircleStyle(isGlass: true))
                Spacer()
            }
        }
        .padding(.horizontal, Metrics.margin)
        .frame(height: Self.height)
    }
}

/// The cover behind the whole player, as if seen through frosted glass.
/// One full-screen layer: the square cover is scaled uniformly until it covers
/// the taller screen dimension, so it reaches under every control with no
/// horizontal band where a square image would otherwise end.
private struct FrostedCover: View {
    let url: URL?
    var animated = false

    @Environment(AppServices.self) private var services
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var drift = false

    /// Blurred small and then enlarged, which looks the same and costs little.
    private static let side: CGFloat = 160

    var body: some View {
        if !reduceTransparency, !services.settings.reduceTransparency {
            GeometryReader { proxy in
                let cover = max(proxy.size.width, proxy.size.height) / Self.side * 1.25
                Artwork(url: url, side: Self.side, hasCorners: false)
                    .saturation(1.5)
                    .blur(radius: 24, opaque: true)
                    .scaleEffect(cover * (animated && drift ? 1.06 : 1))
                    .offset(x: animated ? (drift ? -14 : 14) : 0, y: animated ? (drift ? 10 : -10) : 0)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .overlay {
                        // Smooth, uniform darkening for legibility; no hard stops.
                        LinearGradient(
                            colors: scheme == .dark
                                ? [.black.opacity(0.38), .black.opacity(0.52), .black.opacity(0.68)]
                                : [.white.opacity(0.42), .white.opacity(0.55), .white.opacity(0.68)],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard animated else { return }
                withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { drift = true }
            }
        }
    }
}

private struct Cover<Moving: View>: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let url: URL?
    /// Small, beside the title.
    let isCompact: Bool
    let bleed: CGSize?
    /// Lies over the cover.
    @ViewBuilder let moving: Moving

    var body: some View {
        Artwork(url: url, side: isCompact ? 64 : nil, hasCorners: bleed == nil)
            .overlay { moving.clipShape(.rect(cornerRadius: bleed == nil ? Metrics.artworkRadius(for: 420) : 0, style: .continuous)) }
            .frame(width: bleed?.width, height: bleed?.width)
            .overlay(alignment: .top) {
                if let bleed {
                    // Keeps the clock readable on any cover.
                    LinearGradient(colors: [.waveBackground.opacity(0.6), .waveBackground.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: bleed.height)
                }
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.45), .init(color: .black.opacity(bleed == nil ? 1 : 0.8), location: 0.64),
                        .init(color: .black.opacity(bleed == nil ? 1 : 0.3), location: 0.82), .init(color: .black.opacity(bleed == nil ? 1 : 0), location: 0.98),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .shadow(color: .black.opacity(isCompact ? 0 : 0.35), radius: 24, y: 12)
            .scaleEffect(isCompact || services.player.looksPlaying || reduceMotion ? 1 : 0.92)
            .animation(.smooth(duration: 0.45), value: services.player.looksPlaying)
            .padding(.horizontal, bleed == nil ? 0 : -Metrics.margin)
            .padding(.top, bleed.map { -$0.height } ?? 0)
    }
}

private struct TrackHeading: View {
    let track: Track
    /// Beside the small cover, where a name has half the room.
    let isCompact: Bool

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var likes = 0

    var body: some View {
        let isLiked = services.library.isLiked(track.id)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    MarqueeText(text: track.title).waveFont(isCompact ? .section : .title)
                    if track.isExplicit { ExplicitBadge() }
                }
                subtitle
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(PlayerInk.secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 24, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            DownloadProgressButton(track: track)

            Button(isLiked ? "Remove from Liked Songs" : "Like", systemImage: isLiked ? "heart.fill" : "heart") {
                services.library.setLiked(track, !isLiked)
                if !isLiked { likes += 1 }
            }
            .contentTransition(.symbolEffect(.replace))
            .buttonStyle(PlayerButtonStyle(width: 44, height: 44))
            .sensoryFeedback(.success, trigger: likes)

            PlayerMoreMenu(track: track).equatable()
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if let message = services.player.failureMessage {
            Label(message, systemImage: "exclamationmark.triangle.fill")
        } else if let artist = track.artists.first, let id = artist.id {
            Button(track.artistLine) { navigator.open(.artist(ArtistSummary(id: id, name: artist.name))) }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the artist")
        } else {
            Text(track.artistLine)
        }
    }
}

/// The ... menu, kept apart from the heading and equatable by song, so
/// seek-bar ticks and Canvas frames never rebuild its (large) contents;
/// SwiftUI builds them when the menu is actually opened. That, plus
/// dropping the frameless column shadow, is what made it lag.
private struct PlayerMoreMenu: View, Equatable {
    let track: Track

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.track.id == rhs.track.id }

    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var showingDNA = false
    @State private var showingKaraoke = false
    @State private var askingEnableAddon = false
    @State private var askingInstallAddon = false

    var body: some View {
        Menu {
            // Custom label + plain style below: MenuStyle.button makes iOS
            // draw its own rectangular plate behind the circle (the square
            // frame Boss keeps seeing), including pressed/highlight states.
            // Plain style draws nothing; the label is only circular glass.
            qualitySection
            Section("Player") {
                Toggle("Frameless", systemImage: "rectangle.inset.filled", isOn: Binding(
                    get: { services.settings.framelessPlayer },
                    set: { services.settings.framelessPlayer = $0 }
                ))
                Toggle("Lyric Line", systemImage: "quote.bubble", isOn: Binding(
                    get: { services.settings.showsLyricLine },
                    set: { services.settings.showsLyricLine = $0 }
                ))
                Toggle("Hide Status Bar", systemImage: "eye.slash", isOn: Binding(
                    get: { services.settings.hideStatusBarInPlayer },
                    set: { services.settings.hideStatusBarInPlayer = $0 }
                ))
            }
            TrackMenu(track: track)
            Button("Song DNA", systemImage: "waveform.path.ecg") { showingDNA = true }
            Button("Karaoke / Vocal Cut", systemImage: "mic.fill") { showingKaraoke = true }
            Section {
                Button("Jam", systemImage: "person.2.wave.2.fill") { navigator.open(.jam) }
                SpeedPicker()
                PitchPicker()
                Menu("Sleep Timer", systemImage: "moon.zzz") { SleepTimerOptions() }
                Button("Between Songs", systemImage: "arrow.triangle.merge") { navigator.open(.mixing) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.10), in: .circle)
                .contentShape(.circle)
                .clipShape(.circle)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .focusEffectDisabled()
        .accessibilityLabel("More")
        .sheet(isPresented: $showingDNA) { SongDNAView(track: track) }
        .sheet(isPresented: $showingKaraoke) { KaraokeSheet() }
        .alert("Addon Is Off", isPresented: $askingEnableAddon) {
            Button("Turn On & Upgrade") {
                for addon in services.addons.addons where !addon.isEnabled {
                    services.addons.setEnabled(addon.id, true)
                }
                services.player.upgradeToLossless()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lossless comes from your addons, and they are all turned off. Turn them on and upgrade this song now?")
        }
        .alert("No Addon Installed", isPresented: $askingInstallAddon) {
            Button("Open Addons") {
                navigator.isNowPlayingOpen = false
                navigator.open(.addons)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lossless comes from an addon. Install one first, then upgrade this song from here.")
        }
        .alert("Audio Quality", isPresented: Binding(
            get: { services.player.qualityMessage != nil },
            set: { if !$0 { services.player.clearQualityMessage() } }
        )) {
            Button("OK", role: .cancel) { services.player.clearQualityMessage() }
        } message: {
            Text(services.player.qualityMessage ?? "")
        }
    }

    /// Current source, plus Upgrade to Lossless / Restore YouTube Quality
    /// for this song only. Position and queue survive the switch.
    @ViewBuilder
    private var qualitySection: some View {
        let player = services.player
        if track.podcast == nil {
            Section("Audio Quality") {
                if let provider = player.streamProvider {
                    Label(
                        player.qualitySource == .addonLossless ? "\(provider) · Lossless"
                            : player.qualitySource == .youTube ? "YouTube" : provider,
                        systemImage: player.streamQuality?.isLossless == true ? "waveform" : "music.note"
                    )
                }
                if player.isSwitchingQuality {
                    Label("Switching quality…", systemImage: "arrow.triangle.2.circlepath")
                } else {
                    if player.qualitySource != .addonLossless, player.streamQuality?.isLossless != true {
                        Button("Upgrade to Lossless", systemImage: "arrow.up.circle") {
                            if services.addons.addons.isEmpty {
                                askingInstallAddon = true
                            } else if !services.addons.addons.contains(where: \.isEnabled) {
                                askingEnableAddon = true
                            } else {
                                player.upgradeToLossless()
                            }
                        }
                    }
                    if player.qualitySource != .youTube {
                        Button("Restore YouTube Quality", systemImage: "play.rectangle") {
                            player.restoreYouTubeQuality()
                        }
                    }
                }
            }
        }
    }

}

/// One line that slides to its end every few seconds when it does not fit.
private struct MarqueeText: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullWidth: CGFloat = 0
    @State private var visibleWidth: CGFloat = 0
    @State private var offset: CGFloat = 0

    private static let gap: CGFloat = 40

    private var scrolls: Bool { !reduceMotion && visibleWidth > 0 && fullWidth > visibleWidth + 1 }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .opacity(scrolls ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { visibleWidth = $0 }
            .background {
                Text(text)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if scrolls {
                    HStack(spacing: Self.gap) {
                        Text(text)
                        Text(text)
                    }
                    .fixedSize()
                    .offset(x: offset)
                }
            }
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    if scrolls { LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .task(id: scrolls ? fullWidth : 0) {
                offset = 0
                guard scrolls else { return }
                let distance = fullWidth + Self.gap
                let duration = distance / 30
                while (try? await Task.sleep(for: .seconds(4))) != nil {
                    withAnimation(.linear(duration: duration)) { offset = -distance }
                    guard (try? await Task.sleep(for: .seconds(duration))) != nil else { return }
                    offset = 0
                }
            }
    }
}

private struct PlayerPanel: View {
    let panel: Navigator.NowPlayingPanel
    let track: Track

    var body: some View {
        switch panel {
        case .lyrics: LyricsPanel(track: track)
        case .queue: QueuePanel()
        }
    }
}

/// Karaoke controls: vocal cut + stereo width, applied live by the DSP chain.
struct KaraokeSheet: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let settings = services.settings
        NavigationStack {
            WaveScrollPage {
                ConnectedGroup(
                    title: "Karaoke",
                    footer: "Vocal Cut lowers centred vocals with mid-side processing and keeps the bass. It is not stem separation, so backing vocals and reverb remain."
                ) {
                    SliderRow(title: "Vocal Cut", value: Binding(get: { settings.vocalCut }, set: { settings.vocalCut = $0 }))
                    SliderRow(title: "Stereo Width", value: Binding(get: { settings.stereoWidth }, set: { settings.stereoWidth = $0 }))
                    Button("Reset") {
                        settings.vocalCut = 0
                        settings.stereoWidth = 0
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Karaoke")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
