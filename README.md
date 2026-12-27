<p align="center">
  <img src="overhead-icon.png" width="96" height="96" alt="Overhead app icon">
</p>

<h1 align="center">Overhead</h1>

<p align="center"><strong>Music, lyrics, and Mac controls in your notch.</strong></p>

<p align="center">
  Hover at the top of your display to see what’s playing.<br>
  Lyrics follow along in the notch, on the lock screen and in the screen saver.
</p>

<p align="center">
  <a href="https://github.com/happywarrior123/overhead/releases/download/v0.50.1/Overhead-0.50.1-Mac-arm64.zip"><strong>↓ Download for Mac</strong></a>
  &nbsp;·&nbsp;
  <a href="#install-from-terminal">Install from Terminal</a>
  &nbsp;·&nbsp;
  <a href="#features">Explore features</a>
  &nbsp;·&nbsp;
  <a href="#build-from-source">Build from source</a>
</p>

<p align="center"><sub>v0.50.1 &nbsp;·&nbsp; macOS 15 or later &nbsp;·&nbsp; Apple silicon download</sub></p>

<p align="center">
  <img src="overhead-hero.jpg" width="100%" alt="Overhead’s open notch at the top of a MacBook Air screen: Flower in a Hurricane, the timeline, shuffle and playback controls, and the current lyric">
</p>

## Features

### A player that lives at the top of your screen

Hover over the notch to reveal playback controls, then click to pin it open. **Settings → About** lists what changed in each version. The compact notch can show album art and a waveform as music plays. On a display without a physical notch, Overhead uses a centered tab below the menu bar.

**Automatic** mode follows the macOS Now Playing session, including compatible players such as Apple Music, Spotify, Podcasts, and browsers. Play, pause, skip, and scrub from the notch. Use shuffle and repeat, and like songs in Spotify or favorite them in Apple Music, with no accounts to connect. Local audio files can play directly in Overhead.

<p align="center">
  <img src="overhead-compact.png" width="320" alt="Overhead’s closed notch with the cover art and a waveform beside the camera">
  <br><sub>The compact notch while a track is playing</sub>
</p>

### Follow the lyrics

Synchronized lyrics show under the player in the notch, on the lock screen, and in the screen saver. Overhead can look up synced lyrics or load an LRC file you provide. Word highlighting uses detailed timing when available.

### Keep the essentials within reach

| Feature | What you can do |
| --- | --- |
| **File Shelf** | Drop files into the notch, drag them back out, or send them with AirDrop. |
| **Calendar & weather** | Glance at upcoming events or swipe to the forecast from the open notch. |
| **Volume & brightness** | Choose a notch or screen-edge overlay and adjust the level from the overlay. |
| **Audio tools** | Shape playback with a five-band equalizer, switch audio output, or enable a live waveform. |
| **Mirror** | Open a compact camera preview with optional Center Stage on supported hardware. |

### On the lock screen and beyond

The optional **Lock Screen Player** puts music controls, artwork, and lyrics around the system clock. Choose which battery, headphone, and weather widgets appear. Covers of any shape, such as video stills, show posters and title logos, show whole here, in the notch and in the screen saver.

<p align="center">
  <img src="docs/overhead-lock.jpg" width="100%" alt="The lock screen with Overhead’s expanded player: the cover, the current lyric beside it, and the song card">
</p>

 The bundled **screen saver** offers Artwork & Lyrics, Full-Screen Artwork, and Clock layouts, with smooth, slow motion: the song’s colors drift behind the cover and lyrics glide from line to line. Preview it in a window or full screen from Settings.

<p align="center">
  <img src="overhead-screensaver.jpg" width="100%" alt="Overhead’s Artwork &amp; Lyrics screen saver with album artwork over soft song colors, the current lyric, the song card, and a small corner clock">
</p>

<sub>The showcase uses the official “Flower in a Hurricane” single artwork and a short lyric excerpt. Track by Justice featuring Tame Impala, SZA, and King Gizzard &amp; the Lizard Wizard.</sub>

## Quick start

### Install from Terminal

On an Apple silicon Mac running macOS 15 or later, paste this command into Terminal.

```sh
/bin/bash -c 'f=$(mktemp -t overhead-install) && /usr/bin/curl --proto =https --proto-redir =https -fsSL https://happywarrior123.github.io/overhead/install.sh -o "$f" && /bin/bash "$f"; result=$?; rm -f -- "$f"; exit "$result"'
```

The installer verifies the download, installs the app, and opens it. In Overhead, open **Settings → General → Setup and permissions** to enable the features you use. [Read the installer script](docs/install.sh).

### Uninstall

Open **Settings → General → Uninstall Overhead…**. It puts your menu bar and sound settings back, moves the app, its screen saver and its files to the Trash, and quits. You can keep your settings in case you reinstall.

If Overhead won’t open, paste this into Terminal. It lists what it will remove and asks first:

```sh
/bin/bash -c 'f=$(mktemp -t overhead-uninstall) && /usr/bin/curl --proto =https --proto-redir =https -fsSL https://happywarrior123.github.io/overhead/uninstall.sh -o "$f" && /bin/bash "$f"; result=$?; rm -f -- "$f"; exit "$result"'
```

Add `--dry-run` or `--keep-settings` when running [the script](docs/uninstall.sh) yourself.

### Download the ZIP

1. [Download the Mac app ZIP](https://github.com/happywarrior123/overhead/releases/download/v0.50.1/Overhead-0.50.1-Mac-arm64.zip) and extract it.
2. Open **Overhead.app** on an Apple silicon Mac running macOS 15 or later. The bundled build is ad-hoc signed. If macOS blocks the downloaded copy, build it locally using the steps below.
3. Use the menu bar icon or hover over the notch. Open **Overhead → Settings → General → Setup and permissions** to configure the features you use.
4. Start a song in your usual player. Overhead defaults to **Automatic** and follows supported Now Playing sessions.

<details>
<summary><strong>Optional integrations and permissions</strong></summary>

- **Likes and favorites.** The heart adds songs to Spotify Liked Songs and Apple Music Favorites through the apps themselves, with no account to connect. For Spotify it presses the like button in the Spotify app using Accessibility; if Spotify’s window isn’t on screen, Spotify comes forward for about half a second. Connecting a Spotify account is optional (explicit tags only).
- **Permissions on demand.** A new install asks only for Accessibility (for the volume and brightness keys). macOS asks about controlling Spotify or Music the first time you press the heart, shuffle, or repeat. Weather uses an approximate location from your internet connection unless you choose **Use Precise Location**, and AirPods listening mode asks for Bluetooth only after **Show AirPods Listening Mode**.
- **Lyrics.** When a lyrics lookup is enabled, Overhead sends track metadata to LRCLIB. Additional lyric sources can be disabled in **Settings → Media**. Imported LRC files are also supported.
- **System features.** Media key handling uses Accessibility. The equalizer and live waveform can require System Audio Recording. Calendar, nearby weather, and the Mirror use their corresponding macOS permissions.
- **Chrome bridge.** Keep the app next to `Overhead Source`, run `zsh "Enable Chrome Bridge.command"` from `Overhead Source`, and load the included `Browser` folder as an unpacked extension. Select **Browser** in Overhead. The bridge is optional for sites already surfaced to macOS Now Playing.
- **Compatibility.** Some system features use macOS interfaces that can change between releases. Check **Settings → General → Compatibility** if an integration stops responding.

</details>

## Build from source

Browse [Overhead Source](Overhead%20Source/) for the Swift and Objective-C code, tests, icons, screen saver, Now Playing helper, and Chrome extension. The [development ZIP](https://github.com/happywarrior123/overhead/releases/download/v0.50.1/Overhead-0.50.1-Mac-Development.zip) bundles the same source with the built app and setup notes.

Install Xcode with a macOS 26 or newer SDK and select it as your active developer directory. From a terminal, run:

```sh
git clone https://github.com/happywarrior123/overhead.git
cd "overhead/Overhead Source"
chmod +x build.sh test.sh "Enable Chrome Bridge.command"
./build.sh
open ../Overhead.app
```

The build targets the architecture of the Mac running it. Build locally on an Intel Mac to get an Intel executable. The script uses a local code-signing identity when available and otherwise signs ad-hoc.

Run `./test.sh` from the same directory to build and test a separate app bundle. See the [source guide](Overhead%20Source/README.md) for test options, integrations, and project structure. The [website source](Overhead%20Website/) is included. The JSON manifest in the repository is an archive of the older 0.15.3 update feed.


## Feedback

[Open an issue](https://github.com/happywarrior123/overhead/issues/new) with your macOS version, Mac model, Overhead version, and steps to reproduce. For display-specific issues, include whether you’re using the built-in display or an external monitor.
