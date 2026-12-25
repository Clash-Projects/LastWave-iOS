# UI specification

The bar: it looks and feels like LastWave, on an iPhone. LastWave means big rounded cards, connected rows and buttons, wide pills, heavy rounded headings and colour that comes from the music. It is not a copy of Apple Music and not a pixel copy of the Android app. Gestures, sheets, menus, haptics and accessibility stay native.

## Rules for every screen

- **Dark and light:** both are designed, on every screen, the player included. Never ship a screen that ignores the appearance.
- **Colour:** neutral surfaces from `WaveColors`: `waveBackground` behind everything, `waveCard` for blocks, `waveControl` for controls and chips, `waveAccent` with `waveOnAccent` for the one main action. No lime, no other brand colour. The only colour comes from covers, plus red for destructive actions. No hex values in views. Text contrast at least 4.5:1, large text 3:1, in both appearances.
- **Type:** `waveFont(_:)` for headings, numbers, buttons and segments: `hero` (one per screen at most), `display`, `title`, `section`, `number`, `button`, `label`. System text styles for rows and running text. No other fixed sizes, except symbols in player controls. Layout must hold at `accessibility2`; rows may grow, text may wrap.
- **Spacing:** `Metrics` only. Screen margin 20. Section gap 32. Section title to content 12. Titles line up with the content under them.
- **Shapes:** blocks `waveCard()` (28). Lists are connected: `connectedRow` or `tintedListRow`, 2 pt gaps, no separators, chevrons only on settings that open a page. Searches use `WaveSearchField`. Choices are `WaveSegments`. Actions are `prominentAction()` / `secondaryAction()` pills or `WaveCircleStyle`.
- **Screen titles:** `waveFont(.display)` in the content of the four tabs, with the navigation bar hidden or empty; pushed screens keep the system bar with its back button and an inline title.
- **Glass:** Liquid Glass only on what floats over content: the tab bar, the mini player, search fields and round buttons (`isGlass`). Before iOS 26 these are solid.
- **Artwork:** always `Artwork`. Squeezed into the square, never cropped.
- **Touch:** every target at least 44x44. Every icon-only button has an accessibility label.
- **Symbols:** SF Symbols that exist on iOS 17, filled and bold for controls.
- **Motion:** springs (`.snappy`, `.smooth`, a little bounce on main controls). Honour Reduce Motion with a cross-fade. Symbols change with `.contentTransition(.symbolEffect(.replace))`.
- **Haptics:** `.sensoryFeedback` only. `.impact(weight: .light)` on play/pause and skip, `.selection` on scrubber release, segments and reorder, `.success` on like, addon installed and account connected.
- **Lists:** native swipe actions, `.onMove`, `.onDelete`, `EditButton`. Switches use `waveToggle()`.
- **States:** every loading screen has loading, error with retry (`LoadingView`) and empty (`ContentUnavailableView`) states.
- **iPad and landscape:** content stays readable, at most 920 wide; detail pages put artwork beside the text at regular width.
- **Words:** short, sentence-like, no jargon, Title Case for titles and buttons. No emoji.

## Shell (player track)

- Four tabs in this order: Home `house.fill`, Search `magnifyingglass`, Stats `chart.bar.fill`, Library `square.stack.fill`. On iPhones from iOS 26.1 the bar is the system's own, with the mini player as its bottom accessory, and it gets small while scrolling down (`SystemBar`). Elsewhere the `TabView` hides its bar and shows the dock below. A `TabView` keeps each tab alive; each tab owns a `NavigationStack` bound to `navigator.path(for:)`.
- **Dock (iPad, and before iOS 26.1):** a floating pill centred at the bottom, `waveCard` with a hairline and a soft shadow, 60 high. The selected tab is a `waveControl` pill holding its icon and its name in bold; the others show the icon. The pill slides between tabs. Tapping the selected tab goes back to its root. Same on iPad.
- **Mini player:** a second pill above the dock, 64 high, tinted with a quiet version of the cover's colour (light in light mode, dark in dark mode): round cover 48, title `.subheadline.weight(.semibold)`, artist `.caption`; play/pause as a filled circle, then next; a 2 pt progress line inside the bottom edge. Tap or swipe up opens the player. Swipe left or right skips. Spinner while loading. Gone while nothing is loaded.
- Content fades into `waveBackground` behind both, and lists scroll clear of them. Both hide under the keyboard.
- `navigator.playlistPicker` presents `PlaylistPickerView`, above Now Playing too.

## Now Playing (player track)

Full-screen cover with a zoom transition; drag down closes it. It follows the appearance: in dark the cover's colours darkened under white text, in light the same colours lightened under near-black text. Both pass contrast.

- **Cover:** as wide as the screen, from the very top, square, its lower part melting into the background. Round close and more buttons lie over its top corners. On a small phone and in landscape it is a rounded card (28) instead. The playing song and the next one get the square 1200 px cover from Apple Music, else Deezer, else YouTube Music; a video frame only when none of them knows the song. In lists the same cover replaces video frames; pictures that are square already stay.
- **Title block:** title `waveFont(.title)`, artist `.body` secondary, opening the artist. Trailing: like and lyrics, as round buttons.
- **Seek bar:** LastWave's wave. The played part is a line that ripples while music plays and lies flat when paused or with Reduce Motion; the rest is a thin flat line; a round knob, larger while dragging. Elapsed and remaining in monospaced digits, with the quality ("Hi-Res Lossless · 24/96") between them, which opens its details. Adjustable in 10-second steps with VoiceOver.
- **Transport:** previous and next as 60 pt circles, and between them a wide 64 pt pill that says Play or Pause next to its symbol. It gets squarer while playing.
- **Bottom row:** three connected pills: shuffle, AirPlay and queue in the middle, repeat. On is filled.
- Volume is left to the phone's buttons.
- Everything fits without scrolling on an iPhone SE: the cover gives way first.
- **Regular width or landscape:** cover and controls left, lyrics or queue right.

**Lyrics panel:** small cover beside the title; lyrics take the rest and fade out at both ends.
- Lines in `waveFont(.title)`, leading aligned, 24 pt apart; duet lines trailing; background vocals smaller.
- Current line at full strength, others at the lowest opacity that still gives 3:1, in both appearances. No blur with Increase Contrast; otherwise distant lines blur up to 2 pt.
- Word sync fills each word from left to right with a soft edge.
- The current line rests at 30 % of the height and moves with `.smooth(duration: 0.5)`. Scrolling by hand pauses following for 4 s. Tapping a line seeks to it. Romanised text under the line when enabled.
- Drive it with `TimelineView(.animation)` limited to the current line, using `livePosition(at:)`. The screen stays awake while lyrics are open and playing.
- Source credit at the end. No lyrics: "No Lyrics for This Song".

**Queue panel:** the same header; connected toggles for shuffle, repeat, autoplay and sleep timer; then "Playing Next" as a connected list with reorder and swipe to remove, history above it. Songs added by autoplay come under "Autoplay".

## Browse track

**Home:** a greeting by time of day in `waveFont(.display)` ("Good evening") with the date under it, and settings as a round button at the trailing edge.
- **Infinite Radio:** a hero card (28, about 200 high) over the colours of a song the listener likes or played last: small "Made for You" pill, the name in `title`, one line of text and a Play pill. It plays that song and its radio. Hidden while there is nothing to start from.
- **Quick access:** a row of tiles for Liked Songs, Downloads, History and Albums: `waveCard`, a symbol in a rounded colour field, the name, the count.
- **Shelves:** title in `section`, content below. `.songs` shelf: four connected rows per column, 88 % of the width, the next column peeking. `.cards` shelf: 160 pt covers with corners by `Metrics`, title, subtitle; artists round. Cards have a context menu. Pull to refresh, more shelves at the end.

**Search:** title, then the search field as a pill on the page. Before typing: recent searches as chips with Clear, then moods as rounded tiles in two columns with their own quiet colours. While typing: suggestions with a fill button. After submit: scope as chips, the top result as a large card, then connected songs, albums, artists, playlists. Debounce 250 ms, cancel stale requests. No results: `ContentUnavailableView.search`.

**Album and playlist:** the cover full width at the top melting into the page, tinted with its colours in both appearances, name in `display` over the lower part, artist and "Album · 2026 · 12 songs" under it; a wide Play pill with shuffle and download as circles beside it; tracks as a connected list. **Artist:** the same header with the name, top songs (five, See All), shelves, about.

## Library and settings track

**Library:** title; tiles in two columns for Liked Songs (large, across both), Albums, Artists, Downloads and History, each with its count; then Playlists as a connected list with New Playlist; then Recently Added as a grid.
**Lists of songs:** Play and Shuffle pills at the top, connected `TrackRow`s, swipe to remove, edit mode to reorder where it means something, `.searchable` past 20 songs, sort menu.
**Downloads:** a card with storage used, active downloads with a ring and cancel, failed ones with the reason and Retry, then finished ones.
**Settings:** connected groups on `waveBackground`, each with a `section` title: Appearance (System, Light, Dark as segments), Audio, Downloads, Lyrics, Addons, Scrobbling, Live Activities, App Icon (black, white or green, drawn from the SVG lines), About with licences and source link. Footers explain only what is not obvious.
**Addons:** reorderable in priority order, status in words, toggle, swipe to delete. The add sheet never shows the whole address after saving, since it can hold a token.
**Equaliser:** ten vertical sliders with frequency labels, a response curve above them, presets, preamp, on/off. Each band is adjustable in 0.5 dB steps with VoiceOver.
**Add to Playlist:** New Playlist first, then playlists with artwork; closes with `.success`.

## Scrobbling (scrobbling track)

One card per service (Last.fm, ListenBrainz): not connected, connected as a name with a switch and Disconnect, or a problem in words with Reconnect. Several can be on at once; each gets every play. A line says how many plays wait to be sent. Last.fm needs the user's own API key and secret, as on Android: say where to get them, with a link. Keys and tokens live in the Keychain and are never shown again or logged.

- A play counts after half the song or four minutes, never for songs of 30 seconds or less.
- Plays that could not be sent are kept on disk and sent later with their original time.

## Stats (stats track)

One source at a time, never added up: the user's choice, else the service connected first, else this device. A menu pill at the top names the source and lists This Device and each connected service. When a service cannot be reached, the last saved numbers show with a small note.

- Segments: Today, Week, Month, Year.
- **Hero card:** "This Month", the listening time in `hero`, plays, and the change from the period before.
- Three tiles: songs, artists, active days.
- **Timeline** card: bars per hour, day or month with a Plays / Time choice; tapping a bar tells its value.
- **By hour** card: 24 capsules, the busiest at full strength, the others quiet, and a sentence naming it.
- **Records:** two tiles per row: best day, longest streak, current streak, average per active day.
- **On repeat:** segments Songs, Artists, Albums; ten ranked rows with cover, plays and a bar relative to the first.
- Nothing played yet: a friendly empty card with a button to Home.

## Widgets track

System fonts, `containerBackground`, tinted and clear rendering modes handled with `widgetRenderingMode` and `widgetAccentable`.
- **Small:** artwork, title, artist, play/pause. **Medium:** artwork left; title, artist, progress, previous/play/next/like right.
- **Accessory circular:** play state in a progress ring. **Rectangular:** title, artist, progress. **Inline:** title and artist.
- **Live Activity, lock screen:** artwork 56, title, artist, progress driven by `ProgressView(timerInterval:)`, transport row. **Dynamic Island:** compact leading artwork, compact trailing waveform; minimal artwork; expanded with artwork, title, progress and transport, staying inside the island's corner margins.
- Empty state: "Nothing Playing" with a button that opens the app.
