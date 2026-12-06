# Vita Launcher

<img src="docs/images/icon.png" width="96" align="right" alt="Vita Launcher icon">

A full-screen app launcher for macOS: your apps as glass bubbles on animated wallpapers,
paged with the trackpad. Native Swift (AppKit, Core Animation, Metal for the wallpapers).

By Ekmadish.

> Not affiliated with or endorsed by Sony Interactive Entertainment. PlayStation and PS Vita
> are trademarks of their respective owners. All artwork, wallpapers and the icon are drawn by
> the app itself; no third-party artwork, sounds or fonts are included.

## Features

- Full-screen honeycomb of app bubbles (4-5-4 or 4-5-4-5-4), pages that follow your fingers
  and settle with a spring.
- Folders, drag to reorder, edit mode with a wallpaper per page.
- Search as you type.
- Built-in animated wallpapers (waves, sky, gradients, aurora) or your own images.
- Opens with ⌃⌥V, the 🚀 Apps key, a four-finger pinch, the Dock icon or a hot corner.
- A setup wizard that makes it the Mac's launcher in a few clicks, and puts the system's
  launcher back just as easily.
- English and Simplified Chinese.

## Requirements

macOS 26 (Tahoe) or later is recommended (the app builds for macOS 14 and later). A trackpad
for the pinch gesture.

## Install

1. Download `VitaLauncher-0.0.1.dmg` from the release page.
2. Open it and drag **Vita Launcher** to **Applications**.
3. The first time, right-click **Vita Launcher** in Applications and choose **Open** (this
   build is not notarised).

## Setup wizard

On first launch (or from the menu-bar icon › Use as the Mac's Launcher…) a short wizard
appears. Each step has one button, ticks green when it is done and moves on by itself:

<img src="docs/images/setup.png" width="480" alt="Setup wizard, step 3">

1. **Open at login**: turn on.
2. **The 🚀 key**: click **Open Settings**, then switch on *Vita Launcher* in
   Privacy & Security › Accessibility.
3. **Four-finger pinch**: click **Turn Off System Pinch**, then pinch thumb and three fingers
   to try it. (On macOS 26 this switch is no longer in System Settings › Trackpad.)
4. **The Dock**: click **Replace in Dock** to put Vita Launcher where the Apps icon was.
5. **Try it**: press 🚀, pinch, or press ⌃⌥V.

**Restore the System Launcher** (Settings) walks the same steps back.

## Keyboard and gestures

| Input | Action |
|---|---|
| ⌃⌥V, 🚀 key, four-finger pinch | Open the launcher |
| Esc, four-finger spread, click empty space, ⌘W | Close it |
| Two-finger swipe, mouse wheel | Change page |
| ↑ ↓, Page Up/Down, Home/End, ⌘1–⌘9 | Change page |
| ← → then Return | Move between bubbles and open one |
| Type | Search |
| Click a page dot | Go to that page |
| ⌘Q | Quit |

## Build from source

Xcode 26 (Swift 6) command-line tools.

```bash
swift test                 # unit tests
scripts/build-app.sh       # builds build/VitaLauncher.app
scripts/install.sh         # installs /Applications/Vita Launcher.app
scripts/make-dmg.sh        # makes build/dist/VitaLauncher-<version>.dmg
```

`scripts/build-app.sh` signs with an Apple Development or Developer ID certificate when one is
in the keychain, ad hoc otherwise (`SIGN_ID` overrides).

### Code layout

- `Sources/VitaCore`: pure logic, unit-tested (grid layout, paging spring, folders, wallpapers,
  key and pinch decoding).
- `Sources/VitaLauncher`: the app (launcher panel, home view and motion, folders, settings,
  setup wizard, system hooks).
- `docs/architecture.md`, `docs/design/`: how it is built and the design values it is tuned to.

## License

No license has been chosen yet: all rights reserved.
