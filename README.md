<p align="center">
  <img src="Assets/AppIcon.png" alt="AuraNotch Logo" width="128" height="128" />
</p>

<h1 align="center">AuraNotch</h1>

AuraNotch is a lightweight music companion for macOS. It adds a floating pill around your MacBook notch for quick music controls and system alerts, and it puts a clean glass music box right on your lock screen so you can pause, skip, scrub, or open a full ambient player with synced lyrics without unlocking your Mac.

## What it does

When you are on your desktop, AuraNotch sits quietly at the top of your screen. Hover over the pill to see what is playing, skip tracks, drag files onto it to send them over AirDrop, or see quick popups when you plug in your charger or connect Bluetooth headphones.

When you lock your Mac, a transparent glass music box appears on top of your normal lock screen. You can control playback right from there without losing focus on your password box. Tap anywhere else on the music box and the album cover smoothly expands into a full screen ambient display with a geometric clock. Tap the large album cover to switch into live synced lyrics over a flowing background. Tap the close button in the top left corner whenever you want to collapse back to your normal lock screen.

## What you need

You need a Mac running macOS 14 or newer. AuraNotch works with YouTube Music, Spotify, Apple Music, and other system media players. If you have Homebrew installed, installing the optional media helper lets AuraNotch respond even faster to track changes across every player.

## How to build and run

1. Clone this repository and open the folder in Terminal.
2. Run the build script to compile the app bundle.

```bash
./build-app.sh
```

3. Open the freshly built `AuraNotch.app` from the project folder or move it into your Applications folder.

```bash
open AuraNotch.app
```

You can also grab a prebuilt copy from the GitHub Actions build artifacts or from the Releases page whenever a new version is tagged. Because AuraNotch is not notarized with a paid Apple Developer account, if macOS blocks it on first launch after dragging it into Applications, run this command once in Terminal and then open it normally.

```bash
xattr -cr /Applications/AuraNotch.app
```

## Permissions and privacy

AuraNotch runs completely on your Mac. It only goes online to fetch album artwork when a player does not provide a clear image and to look up synced lyrics for the song currently playing. Nothing about your listening habits or system state is tracked or shared.

To show clickable controls directly on top of the macOS lock screen, AuraNotch loads Apple's built in SkyLight window framework at runtime. Because of this, AuraNotch is distributed outside the Mac App Store.

## License

AuraNotch is released under the MIT License. See the LICENSE file for the full text.
