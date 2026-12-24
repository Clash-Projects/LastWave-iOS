# Native iOS app: architecture and ownership

SwiftUI, Swift 6 with complete concurrency checking, iOS 18+. No third-party packages. The Flutter app in `lib/` and `ios/` is separate and must not be touched.

## Layers

`Features` (views) → `Contracts` (protocols and models) ← `Audio`, `Services` (implementations). `App/AppServices` is the only place that knows concrete types. Views read `@Environment(AppServices.self)`.

`-demo YES` swaps in `Demo/` services: made-up songs, no network. CI screenshots use it, with `-screen <LaunchOptions.Screen>` to open a screen.

## Ownership

| Path | Owner | Must provide |
|---|---|---|
| `LastWave/App`, `Contracts`, `Shared/*.swift`, `Demo`, `Generated`, `project.yml`, `docs` | Lead (locked) | |
| `LastWave/Audio`, `LastWaveTests/Audio` | Audio | `PlayerEngine`, `HybridFileWriter` |
| `LastWave/Services/YouTube`, `LastWaveTests/YouTube` | YouTube | `YouTubeCatalog`, `YouTubeStreamResolver` |
| `LastWave/Services/{Addons,Lyrics,Storage,Downloads}`, `LastWaveTests/Services` | Addons and data | `AddonStore`, `AddonStreamResolver`, `LyricsRepository`, `LibraryStore`, `DownloadManager` |
| `LastWave/DesignSystem`, `LastWave/Resources` | Lead (locked) | |
| `LastWave/Features/{Root,Player}`, `LastWaveTests/UI/Player` | Player UI | `RootView`, `MiniPlayer`, `NowPlayingView` |
| `LastWave/Features/Browse`, `LastWaveTests/UI/Browse` | Browse UI | Home, Search, album, artist and playlist views |
| `LastWave/Features/{Library,Settings}`, `LastWaveTests/UI/Library` | Library UI | Library, lists, Downloads, Settings, Addons, Equaliser |
| `LastWaveWidgets`, `LastWave/LiveActivity`, `LastWave/Shared/WidgetViews`, `LastWaveTests/Widgets` | Widgets | `NowPlayingBridge`, `WidgetPreviewScreen` |
| `.github/workflows/ios-ci.yml`, `scripts` | CI and visual QA | Screenshots, IPA |

Someone who needs a change in another owner's path asks the lead; they do not edit it.

## Not ported

| Dropped | Why |
|---|---|
| USB bit-perfect driver, DAC hardware volume, internal direct and Qualcomm direct output | Android audio HAL only |
| System audio effects broadcast (Wavelet, Dolby panels) | No system-wide effects on iOS |
| Internal audio capture for recognition | Not available to apps |
| Widevine provider modules | No built-in Widevine; the app no longer resolves through them |
| APK updater, battery optimisation, stop-on-swipe-away | Not applicable |
| AGSL shaders, Material 3 theming, Monet, nav bar styles, custom fonts | Replaced by system design |
| ColorOS and OriginOS lyric cards | Replaced by Live Activities |
| Discord IPC presence | Talks to the Android Discord app |

Later milestones, not in this one: account sign-in and sync (YouTube, Spotify), scrobbling, Jam, podcasts, stats, AutoMix, CarPlay.
