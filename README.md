<p align="center">
  <img src="Assets/AppIcon.png" alt="LunaNotch Logo" width="128" height="128" />
</p>

<h1 align="center">LunaNotch</h1>

<p align="center">
  An open-source macOS Dynamic Island, Lock Screen ambient player, and Quick Share hub — built natively in Swift with zero idle CPU overhead.
</p>

## Core Features

- **Dynamic Island Notch** — Hover or press `⌃⌥N` to control Apple Music, Spotify, YouTube Music, and system media, run a Focus Timer, manage a File Shelf with AirDrop & quick image conversion, or glance at charging and Bluetooth alerts.
- **Lock Screen Music Box & Synced Lyrics** — Displays a glass music controller directly on the macOS lock screen without stealing password focus. Click to expand into a full-screen ambient player with a geometric serif clock and live synced lyrics.
- **Native Quick Share** — Send and receive files with nearby Android and Windows devices right from the notch via the bundled Rust `lunanotch-quickshare` helper over private stdin/stdout (no localhost ports).
- **Battery-First Power Governor** — Drops to 0 Hz when idle or asleep, automatically hides in fullscreen apps, and adapts to macOS Low Power Mode.

### Opt-In Extras (Disabled by Default)

Enable anytime in **LunaNotch Settings** or the menu bar:
- **Desktop Widgets** — Lightweight WebKit desktop widgets (Übersicht-compatible, zero Node.js, SHA-256 shell approval).
- **Calendar & Reminders** — Upcoming EventKit schedule inside the notch.
- **Camera Mirror** — Live-only preview inside the notch (never records).
- **Hardware HUD Replacement** — Custom notch HUD for volume, brightness, and keyboard backlight.
- **Desktop Mascots** — Optional screen pets and custom sprite packs.

## Requirements

- macOS 14 (Sonoma) or newer
- Works with Apple Music, Spotify, YouTube Music, and system media players
- Optional: installing `media-control` via Homebrew enables faster track metadata across browsers and third-party players

## Download & Install

Grab the latest `LunaNotch.dmg` from the [Releases](https://github.com/BossEmmanuel-lab/LunaNotch/releases) page and drag **LunaNotch.app** into `/Applications`.

Because LunaNotch is free, open-source, and ad-hoc signed (not notarized with a paid Apple Developer account), run this once if macOS blocks first launch:

```bash
xattr -cr /Applications/LunaNotch.app
```

## Build from Source

Prerequisites: Xcode Command Line Tools (`swift`) and Rust (`cargo`) for the Quick Share helper.

```bash
git clone https://github.com/BossEmmanuel-lab/LunaNotch.git
cd LunaNotch
./build-app.sh
open LunaNotch.app
```

`build-app.sh` compiles the Swift release binary, builds `lunanotch-quickshare` from `QuickShareHelper/`, bundles `LunaNotch.app`, and ad-hoc signs it.

## Privacy & Permissions

LunaNotch runs locally on your Mac with zero telemetry or tracking. It only accesses the network to fetch missing album artwork, look up synced lyrics, or check GitHub Releases when you click **Check for Updates…**.

To render clickable controls on the macOS lock screen, LunaNotch loads Apple's built-in SkyLight framework at runtime, which is why it is distributed outside the Mac App Store. See [SECURITY.md](SECURITY.md) for details.

## License

LunaNotch is open-source software released under the [MIT License](LICENSE).
