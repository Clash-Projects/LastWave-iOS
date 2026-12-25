<div align="center">

<img src="docs/banner.png" alt="LastWave for iOS: Home, Now Playing, Lyrics and Search" width="100%" />

<h1>LastWave for iOS</h1>

**A native YouTube Music client for iPhone and iPad, with Lossless addons, Automix, synced lyrics and Liquid Glass.**

<br/>

<p align="center">
  <a href="https://t.me/clashprojects" target="_blank"><img src="docs/badges/btn_telegram_support.svg" alt="Telegram Support" height="42" /></a>
  <a href="https://t.me/MaterialYouApp" target="_blank"><img src="docs/badges/btn_telegram_channel.svg" alt="Telegram Channel" height="42" /></a>
  <a href="https://discord.gg/DmyM2p2fMe" target="_blank"><img src="docs/badges/btn_discord.svg" alt="Discord Community" height="42" /></a>
</p>

</div>

---

## Overview

LastWave for iOS is written from scratch in Swift and SwiftUI, with no third-party packages. It brings the features of the Android app, [LastWave-Native](https://github.com/Clash-Projects/LastWave-Native), to iPhone and iPad.

It is a **pre-release**, so expect some bugs. The earlier Flutter version is on the [`legacy`](https://github.com/Clash-Projects/LastWave-iOS/tree/legacy) branch.

---

## Features

<table>
  <tr>
    <td width="50%" valign="top">

#### Playback
- Songs, music videos and podcasts from YouTube Music
- Background playback with Lock Screen and Dynamic Island controls
- Automix and Crossfade, with a live view of both songs' BPM
- Downloads for offline listening
- Sleep timer

</td>
    <td width="50%" valign="top">

#### Audio
- Lossless and Hi-Res through addons
- Falls back to the next best quality when one is missing
- 10-band equalizer
- AutoEQ headphone profiles

</td>
  </tr>
  <tr>
    <td width="50%" valign="top">

#### Lyrics & Discovery
- Synced lyrics from 11 sources, and you choose which
- Translation and romanization
- Share lyrics as cards
- Spotify Canvas and animated covers
- Infinite Radio and song recognition

</td>
    <td width="50%" valign="top">

#### Library & Account
- YouTube Music and Spotify sign-in with library sync
- Import playlists from Spotify, Apple Music and YouTube links
- CSV and M3U import, backup and restore
- Your own playlists, liked songs, albums and artists

</td>
  </tr>
  <tr>
    <td width="50%" valign="top">

#### Stats & Social
- Listening stats kept on your device
- Last.fm and ListenBrainz scrobbling
- Jam: listen together with friends

</td>
    <td width="50%" valign="top">

#### Interface
- Light and dark, with colours from the cover
- Liquid Glass on iOS 26
- Home Screen widgets and Live Activities
- Black, white or green app icon

</td>
  </tr>
</table>

---

## Getting Started

### Installation

| Platform | Source |
|:---|:---|
| **iPhone / iPad** | [Releases](https://github.com/Clash-Projects/LastWave-iOS/releases): unsigned `LastWave.ipa`, **iOS 17 or later** |
| **Android** | [LastWave-Native](https://github.com/Clash-Projects/LastWave-Native) |
| **Windows, Linux, macOS** | [LastWave-Desktop](https://github.com/Clash-Projects/LastWave-Desktop/releases) |

There is no App Store release. Install the `.ipa` with **SideStore**, **AltStore** or another signing tool.

### Quick Setup

1. Open the app and start playing. No account is needed.
2. *(Optional)* In **Settings**, add your addons for Lossless and Hi-Res, connect YouTube Music or Spotify, and pick your headphones.

---

## Building from Source

You need a Mac with **Xcode 26** and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone https://github.com/Clash-Projects/LastWave-iOS.git
cd LastWave-iOS
xcodegen generate
open LastWave.xcodeproj
```

Addons that need signed requests refuse a build without the signing secret. If you have it, set `ADDON_CLIENT_SECRET` and run `python3 scripts/embed_secrets.py` before `xcodegen generate`.

How the code is organised: [docs/native-architecture.md](docs/native-architecture.md).

---

## Support the Project

If LastWave has been useful to you, consider supporting its development.

<div align="left">
  <table style="margin: 0 auto; border-collapse: collapse; border: none;">
    <tr>
      <td align="center" style="padding: 15px; border: none;">
        <a href="https://buymeacoffee.com/ajisth" target="_blank" style="text-decoration:none;"><img src="docs/badges/bmac.png" alt="Buy Me A Coffee" width="140" style="border-radius: 12px; box-shadow: 0 8px 16px rgba(0,0,0,0.2);"/></a>
      </td>
      <td align="center" style="padding: 15px; border: none;">
        <a href="https://buymeachai.ezee.li/ajisth69" target="_blank" style="text-decoration:none;"><img src="docs/badges/upi.png" alt="UPI (Buy Me A Chai)" width="140" style="border-radius: 12px; box-shadow: 0 8px 16px rgba(0,0,0,0.2);"/></a>
      </td>
      <td align="center" style="padding: 15px; border: none;">
        <a href="https://github.com/sponsors/ajisth69" target="_blank" style="text-decoration:none;"><img src="docs/badges/github_sponsors.svg" alt="GitHub Sponsors" width="140" style="border-radius: 12px; box-shadow: 0 8px 16px rgba(0,0,0,0.2);"/></a>
      </td>
    </tr>
  </table>
</div>

---

## Credits

- **[LastWave-Native](https://github.com/Clash-Projects/LastWave-Native)**: the Android app this one is based on, and [everyone who helped it](https://github.com/Clash-Projects/LastWave-Native/blob/main/docs/credits.md)
- **[Metrolist](https://github.com/MetrolistGroup/Metrolist)**, **[InnerTubeX](https://github.com/MetrolistGroup/innertubex)** and **[QuackJS](https://github.com/MetrolistGroup/quackjs)**: YouTube playback
- **[AutoEQ](https://github.com/jaakkopasanen/AutoEq)**: headphone measurements
- **[LRCLIB](https://lrclib.net/)**, **[Better Lyrics](https://github.com/better-lyrics/better-lyrics)** and **[LyricsPlus](https://github.com/ibratabian17/YouLyPlus)**: synced lyrics
- **[Google Sans Flex](https://github.com/googlefonts/googlesans-flex)**: the app's font

Licensed under [GPL-3.0](LICENSE). What was adapted from where is in [UPSTREAM_NOTICES.md](UPSTREAM_NOTICES.md).

---

## Contributors

LastWave wouldn't be possible without our incredible community of contributors. Thank you for making it better every day!

<p align="center">
  <a href="https://github.com/Clash-Projects/LastWave-iOS/graphs/contributors">
    <img src="https://contrib.rocks/image?repo=Clash-Projects/LastWave-iOS" alt="Contributors" />
  </a>
</p>

---

## Disclaimer

LastWave is an open-source, non-commercial application developed strictly for educational and research purposes.

- **No Affiliation:** This project is not affiliated with, funded, authorized, endorsed by, or in any way associated with Google LLC, YouTube, YouTube Music, Spotify, Apple Inc., Last.fm, or any of their subsidiaries.
- **Content Delivery:** LastWave does not host, store on private servers, or distribute copyrighted media. All playback streams and metadata are resolved directly from public endpoints.
- **Trademarks:** All product names, logos, trademarks, and registered trademarks belong to their respective owners.
