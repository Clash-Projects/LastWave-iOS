# Upstream notices

LastWave-iOS incorporates and adapts user-interface code from
[Clash-Projects/LastWave-Native](https://github.com/Clash-Projects/LastWave-Native),
Copyright the LastWave-Native contributors, licensed under the GNU General Public
License, version 3.0 (GPL-3.0).

Parts of it are ported to Swift and SwiftUI for iOS and iPadOS. The earlier Flutter app,
with its own list of adapted files, is on the `legacy` branch.

YouTube playback also follows these projects of the
[Metrolist group](https://github.com/MetrolistGroup), Copyright their contributors, GPL-3.0,
rewritten in Swift and changed for this app in December 2026:

- [Metrolist](https://github.com/MetrolistGroup/Metrolist): `LastWave/Audio/OpusInMP4.swift`
- [InnerTubeX](https://github.com/MetrolistGroup/innertubex): `LastWave/Audio/SabrSession.swift`,
  `LastWave/Resources/Scripts/attestation.js`, `LastWave/Services/YouTube/YouTubeAttestation.swift` and the
  list of players in `LastWave/Services/YouTube/YouTubeStreamResolver.swift`
- [QuackJS](https://github.com/MetrolistGroup/quackjs): the landmarks in
  `LastWave/Services/YouTube/YouTubePlayerScript.swift`

The full GPL-3.0 license is included in `LICENSE`. This repository's combined
work is distributed under GPL-3.0, subject to the terms of that license and
the separate licenses of third-party dependencies and assets.

## Fonts

- `LastWave/Resources/Fonts/GoogleSansFlex.ttf`: Google Sans Flex, Copyright 2015 The Google Sans Flex Authors, under the SIL Open Font License 1.1 (`LastWave/Resources/Fonts/OFL.txt`).
