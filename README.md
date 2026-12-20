# Sora 2.0 — Native iOS (SwiftUI + Metal + CoreAudio)

Standalone native iOS audiophile music player targeting **iOS 17.0+** (verified for **iPhone 11 / iOS 17.2.1**), kept completely separate from the Android/React codebase.

## Highlights
- **Zero third-party dependencies** — 100% Apple first-party frameworks (`SwiftUI`, `Metal`, `AVFoundation`, `CoreAudio`, `MediaPlayer`, `CryptoKit`), producing an ultra-compact `.ipa`.
- **Native CoreAudio Engine** (`SoraAudioEngine.swift`):
  - **Bit-Perfect Mode**: bypasses EQ/DSP, locks node gain to unity, requests native track sample rate via `AVAudioSession.setPreferredSampleRate` (works with USB DACs via Lightning-to-USB Camera Adapter).
  - **DSP Mode**: 10-band / 5-band parametric EQ (`31..16k Hz`), Preamp (`-12..+12 dB`), real-time Mid/Side Stereo Width (`0..200%`), and 6 Audiophile Presets.
  - Background audio, Lock Screen / Control Center (`MPNowPlayingInfoCenter`), AirPods / headset remote commands, call interruption handling, and headphone-disconnect auto-pause.
- **Sora Tactile UI**:
  - **Alabaster** (`#F0F3F8`), **Obsidian Studio** (`#1A1D24`), and **System** neumorphic themes.
  - **Metal Shaders** (`SoraShaders.metal`) for bead-blasted turntable plinth & concentric micro-groove vinyl with bowtie light sheen.
  - **Interactive Vinyl Platter Scrubbing** (`±15s` per 360° turn with haptic ticks every 15°).
  - **Subtle Album-Art Accent Tinting**, **3D Fanned Card Stack**, **A–Z Fast-Scroll Rail**, **Favorites / Recent / Most Played**, **Album/Artist/Folder Detail Headers**, **Swipe-to-Remove Queue + Undo + Save as Playlist**, **`.m3u` Import/Export**, **Synced Lyrics (`.lrc` + LRCLIB)**, and **Offline Crash Log** in Diagnostics.

---

## How to Build `Sora-iOS.ipa` (No Mac Required!)

Because iOS apps must be compiled with Xcode on macOS, this folder includes a ready-to-run **GitHub Actions** workflow (`.github/workflows/build-ios.yml`):

1. Push **just this `sora-ios/` folder** to a new GitHub repository (public or private — GitHub includes free macOS Actions minutes):
   ```bash
   cd sora-ios
   git init
   git add .
   git commit -m "Initial Sora 2.0 Native iOS"
   git branch -M main
   git remote add origin https://github.com/<YOUR_USER>/sora-ios.git
   git push -u origin main
   ```
2. Open your repo on GitHub → **Actions** tab → click the **Build Sora iOS (.ipa)** run.
3. Once it finishes (~2–3 min), download **`Sora-iOS-IPA`** (`Sora-iOS.ipa`) from the **Artifacts** section.

*(If you do have a Mac with Xcode 15.2+, run `brew install xcodegen && xcodegen generate && open Sora.xcodeproj` and hit Run directly onto your iPhone.)*

---

## How to Install `Sora-iOS.ipa` on iPhone 11 (iOS 17.2.1)

- **Sideloadly** (Windows/macOS) or **SideStore** (self-refreshing directly on iPhone over Wi-Fi):
  1. Connect your iPhone 11 via USB, drop `Sora-iOS.ipa` into Sideloadly (or import into SideStore).
  2. Sign with your Apple ID (free Apple ID refreshes every 7 days; paid Developer account lasts 1 year).
  3. On iPhone: **Settings → General → VPN & Device Management → Trust** your certificate, and enable **Developer Mode** under **Privacy & Security** if prompted.

## Adding Music on iPhone
- Open **Sora → Choose Folder** (select any music folder in the iOS **Files** app — Sora persists folder access via security-scoped bookmarks), **OR**
- Drop FLAC / ALAC / WAV / MP3 / M4A folders directly into **Files app → On My iPhone → Sora** and tap Refresh.
