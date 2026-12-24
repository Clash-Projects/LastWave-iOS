# UI specification

The bar: someone who opens LastWave next to Apple Music should not be able to tell which one is third-party. Use what the system gives; draw something custom only where this document says so.

## Rules for every screen

- **Type:** system text styles only (`.largeTitle` … `.caption2`). No fixed font sizes, except symbol sizes in player controls. Layout must hold at `accessibility2`; rows may grow, text may wrap.
- **Colour:** semantic only: `.primary`, `.secondary`, `.tint`, `Color(.systemBackground)`, `Color(.secondarySystemGroupedBackground)`. No hex values outside the asset catalogue. Text contrast at least 4.5:1, large text 3:1, in both appearances.
- **Spacing:** `Metrics` only. Screen margin 20. Section gap 32. Section title to content 12.
- **Glass:** controls that float over content (mini player, tab bar, player buttons). Never behind lists, cards or text blocks, and never glass on glass.
- **Artwork:** always `Artwork`. Never crop.
- **Touch:** every target at least 44×44. Every icon-only button has an accessibility label.
- **Symbols:** SF Symbols that exist on iOS 18. Transport: `play.fill`, `pause.fill`, `backward.fill`, `forward.fill`. Like: `heart` / `heart.fill`. Lyrics: `quote.bubble`. Queue: `list.bullet`. AirPlay: `AVRoutePickerView`.
- **Motion:** system springs (`.snappy`, `.smooth`). Honour Reduce Motion: replace movement with a cross-fade. Symbols change with `.contentTransition(.symbolEffect(.replace))`.
- **Haptics:** `.sensoryFeedback` only. `.impact(weight: .light)` on play/pause and skip, `.selection` on scrubber release and reorder, `.success` on like and addon installed. None on plain navigation.
- **Lists:** native swipe actions, `.onMove`, `.onDelete`, `EditButton`. No custom drag handling.
- **States:** every loading screen has loading, error with retry (`LoadingView`) and empty (`ContentUnavailableView`) states.
- **iPad and landscape:** content stays readable. Detail pages put artwork beside the text at regular width; the tab bar uses `.sidebarAdaptable`.
- **Words:** short, sentence-like, no jargon, Title Case for titles and buttons as Apple does. No emoji.

## Shell (player track)

- `TabView` with `Tab`: Home `house.fill`, Library `music.note.square.stack.fill`, and Search with `role: .search`.
- iOS 26: `.tabViewBottomAccessory { MiniPlayer() }` and `.tabBarMinimizeBehavior(.onScrollDown)`. Show no accessory while nothing is loaded.
- iOS 18: the mini player floats above the tab bar in a `safeAreaInset(edge: .bottom)` placed inside each tab, 8 pt side inset, 56 pt high, 14 pt continuous corners, `floatingGlass`. Lists must scroll clear of it.
- Each tab owns a `NavigationStack` bound to `navigator.path(for:)`.
- `navigator.playlistPicker` presents `PlaylistPickerView` in a `.medium`/`.large` sheet, above Now Playing too.

**Mini player:** artwork 40 (30 when the accessory is inline), title `.subheadline.weight(.medium)`, artist `.caption` secondary, one line each; play/pause and next at the trailing edge. Tapping anywhere else opens Now Playing. Swipe up opens it too. A loading state shows a spinner in place of play.

## Now Playing (player track)

Full-screen cover opened with a zoom transition from the mini player artwork; drag down closes it. Always dark content on an artwork-coloured background, in both appearances.

- **Background:** the artwork's two or three dominant colours as a slow `MeshGradient`, darkened until white text passes contrast. Static with Reduce Motion, Low Power Mode or when paused.
- **Order, top to bottom:** grabber (36×5) below the Dynamic Island safe area; artwork; title block; scrubber; transport; volume; bottom row.
- **Artwork:** width minus 2×24, corner 14, soft shadow (radius 24, y 12, 35 % black). Scales to 0.86 when paused, `.smooth` spring.
- **Title block:** title `.title3.weight(.semibold)`, artist `.title3` at 70 % white, tapping opens the artist. Long titles marquee once every few seconds; with Reduce Motion they truncate. Trailing: like and more (`ellipsis`) as 32 pt circles with 44 pt targets.
- **Scrubber:** custom, as in Apple Music. Capsule 7 pt, 12 pt while dragging; no knob; elapsed and remaining `.caption.monospacedDigit()`; quality badge centred between them, tapping it shows codec, depth, rate and provider. Accessible as an adjustable control in 10-second steps.
- **Transport:** previous, play/pause, next. Symbols 32, 44, 32 pt, spread evenly.
- **Volume:** `MPVolumeView` slider, tinted white. Hidden in demo mode, where the simulator has none, keeping its height.
- **Bottom row:** lyrics, AirPlay, queue. The active panel's button is filled.
- **Heights:** on a small phone (iPhone SE, 667 pt) everything fits without scrolling: the artwork gives way first, then the volume row.
- **Regular width or landscape:** artwork and controls on the left, lyrics or queue on the right.

**Lyrics panel:** artwork shrinks to 64 beside the title; lyrics take the rest and fade out at both ends (24 pt mask).
- Lines `.title.bold()`, leading aligned, 24 pt apart; duet lines trailing aligned; background vocals `.title3`.
- Current line full white; others at the lowest white opacity that still gives 3:1 on the lightest background allowed (about 45 %). No blur when Increase Contrast is on; otherwise distant lines blur up to 2 pt.
- Word sync fills each word from left to right with a soft edge as it is sung; unsung words of the current line 15 points brighter than the other lines.
- The current line rests at 30 % of the panel height and moves with `.smooth(duration: 0.5)`. Scrolling by hand pauses following for 4 s.
- Tapping a line seeks to it. Romanised text sits under the line in `.body` at 60 % when enabled.
- Drive it with `TimelineView(.animation)` limited to the current line, using `livePosition(at:)`. The screen stays awake while lyrics are open and playing.
- Source credit at the end in `.footnote`. No lyrics: "No Lyrics for This Song".

**Queue panel:** the same small header; a row with shuffle, repeat, autoplay and sleep timer toggles as capsules; then "Playing Next" with reorder and swipe to remove, and history above, reached by scrolling up. Songs added by autoplay come under an "Autoplay" heading only when that setting is on.

## Browse track

**Home:** large title "Home", settings `gearshape` in the toolbar. Shelves in a lazy stack, pull to refresh, more shelves loaded at the end.
- `.songs` shelf: four rows per column, columns 88 % of the width, `.scrollTargetBehavior(.viewAligned)`, the next column peeking.
- `.cards` shelf: 160 pt cards, title `.subheadline` (two lines), subtitle `.footnote` secondary (one line). Artists are circles with centred text.
- Section title `.title2.bold()`.
- Cards support a context menu: Play, Shuffle, Save.

**Search:** `.searchable`. Before typing: recent searches with Clear, then a browse grid of colour tiles for moods, two columns, 16:9, 12 pt corners. While typing: suggestions, each with `magnifyingglass` and an `arrow.up.backward` fill button. After submit: scope picker as a horizontally scrolling chip row, top result as a large row, then songs, albums, artists, playlists. Debounce 250 ms, cancel stale requests. No results: `ContentUnavailableView.search`.

**Album:** artwork 240 centred, title `.title2.bold()`, artist in tint as a button, then "Album · 2026 · Lossless"-style meta in `.footnote`. Play and Shuffle side by side, equal width, 48 high. Tracks numbered. Footer: song count and total time. Toolbar: save (`plus` / `checkmark`), download, more.
**Playlist:** the same with artwork rows. **Artist:** a full-bleed header 340 high with a gradient scrim and the name in `.largeTitle.bold()`, collapsing into the bar on scroll; a round play button; top songs (five, "See All"); shelves; about.

## Library and settings track

**Library:** large title; a list of large rows with tinted symbols (Liked Songs, Playlists, Albums, Artists, Downloads, History) then "Recently Added" as a two-column grid. Playlists live on this screen under their own heading with New Playlist.
**Lists of songs:** Play and Shuffle at the top, `TrackRow`, swipe to remove, edit mode to reorder where it means something, `.searchable` to filter past 20 songs, sort menu.
**Downloads:** storage used as a footnote, active downloads with a determinate ring and cancel, failed ones with the reason and Retry, then finished ones.
**Settings:** a standard inset-grouped `Form`: Appearance, Audio (Wi-Fi, cellular, equaliser, normalise), Downloads, Lyrics, Addons, Live Activities, About with licences and source link. System controls only. Footers explain only what is not obvious.
**Addons:** reorderable list in priority order (say so in the footer), status dot with words as well as colour, toggle, swipe to delete. The add sheet has one URL field with paste, a clear error under the field, and never shows the whole address after saving, since it can hold a token.
**Equaliser:** ten vertical sliders with frequency labels, a smooth response curve above them (Swift Charts), presets menu, preamp, on/off toggle in the toolbar. Usable with VoiceOver: each band is adjustable in 0.5 dB steps.
**Add to Playlist:** New Playlist first, then playlists with artwork; closes with `.success`.

## Widgets track

System fonts, `containerBackground`, tinted and clear rendering modes handled with `widgetRenderingMode` and `widgetAccentable`.
- **Small:** artwork, title, artist, play/pause. **Medium:** artwork left; title, artist, progress, previous/play/next/like right.
- **Accessory circular:** play state in a progress ring. **Rectangular:** title, artist, progress. **Inline:** title and artist.
- **Live Activity, lock screen:** artwork 56, title, artist, progress driven by `ProgressView(timerInterval:)`, transport row. **Dynamic Island:** compact leading artwork, compact trailing waveform; minimal artwork; expanded with artwork, title, progress and transport, staying inside the island's corner margins.
- Empty state: "Nothing Playing" with a button that opens the app.
