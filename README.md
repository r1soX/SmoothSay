<div align="center">

<img src="Sources/SmoothSayApp/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" alt="SmoothSay App Icon" width="128" height="128" />

# SmoothSay

**English** · [Русский](README.ru.md)

**100% offline voice dictation, meeting recorder, and local AI text editor for Apple Silicon Macs.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/r1soX/SmoothSay/releases)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-blue?logo=apple)](https://github.com/r1soX/SmoothSay/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](Package.swift)
[![Latest Release](https://img.shields.io/github/v/release/r1soX/SmoothSay?include_prereleases&color=brightgreen)](https://github.com/r1soX/SmoothSay/releases)
[![Privacy](https://img.shields.io/badge/Privacy-100%25%20Local-2ea44f)](#privacy--security)

[Website](https://r1sox.github.io/SmoothSay/) · [Download Latest Release](https://github.com/r1soX/SmoothSay/releases) · [Changelog](CHANGELOG.en.md) · [Report an Issue](https://github.com/r1soX/SmoothSay/issues)

<br />

<img src="assets/screenshots/overview.png" alt="SmoothSay Overview" width="820" />

</div>

---

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/screenshots/files-and-video.png" alt="Files, Video & Meeting Recorder" />
      <br />
      <sub><b>Files, Video, Meeting Recorder & Watch Folder</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/screenshots/settings-hud.png" alt="Floating HUD Appearance & Settings" />
      <br />
      <sub><b>5 Voice-Reactive HUD Animations & Settings</b></sub>
    </td>
  </tr>
</table>

---

## Why SmoothSay?

SmoothSay is a native, lightweight macOS menu bar app built in Swift and SwiftUI. Hold a key, speak naturally in Russian, English, or mixed RU+EN, and your words appear instantly at your cursor — with zero subscriptions, zero cloud uploads, and optional one-click local AI polishing.

| Capability | SmoothSay | Typical Paid Tools |
| :--- | :---: | :---: |
| **Offline `whisper.cpp` Metal STT (Large v3 Turbo)** | Free & Unlimited | Paid Pro tier |
| **Global Push-to-Talk & Custom Hotkeys** | Included | Included / Paid |
| **1-Click Local AI Editor (`Qwen2.5` via `llama.cpp`)** | Included (Zero Setup) | BYO API / Paid |
| **Batch Audio & Video Transcription (`.mp4`, `.mov`, `.m4a`, `.mp3`, `.wav`, `.ogg`)** | Included | Paid Pro tier |
| **Meeting Recorder (Mic + Mac System Audio via `ScreenCaptureKit`)** | Included | Paid Pro tier |
| **Watch Folder Auto-Transcription** | Included | Paid Pro tier |
| **Export `.txt`, `.md`, `.srt`, `.vtt`, `.pdf` + Local AI Summary & Q&A** | Included | Paid Pro / Subscription |
| **Voice Snippets, Searchable History & Usage Stats** | Included | Subscription |
| **Cloud Tracking / Data Collection** | **None (100% Local)** | Often Cloud-Only |

---

## Key Features

### 🎙️ Instant Global Dictation
- **Apple Silicon Metal Acceleration:** Powered by `whisper.cpp` (`Large v3 Turbo`, `Medium`, `Small`, `Base`) with automatic RU+EN code-switching or focused single-language mode.
- **Flexible Activation:** Hold or double-tap `Right Option`, `Left Option`, `Fn / 🌐`, or record any custom shortcut combination (`⌥ Space`, `⌘ ⇧ D`, etc.).
- **Safe Text Insertion:** Inserts directly into the active app via Accessibility / transient pasteboard while preserving and restoring your previous clipboard contents (including images and rich text).
- **Audio Comfort:** Dedicated microphone selector with automatic fallback, optional start/stop sound cues, and automatic system volume ducking while recording.

### 🎨 Customizable Floating HUD
- **5 Voice-Reactive Animations:** Choose between *Classic Bars*, *Fluid Wave*, *Voice Orb*, *Pulse Dots*, and *Spectrum* — with a live animated preview right inside Settings.
- **Flexible Layout:** Anchor the HUD at the bottom center or top center (under the notch) and toggle the elapsed recording timer (`0:07`).
- **Full Localization:** Instant live switching between Russian and English across menus, windows, and the HUD.

### ✨ 1-Click Local AI Editor
- **Zero Server Setup:** Click one button in Settings to automatically download the official Apple Silicon `llama-server` runtime and a compact `Qwen2.5` model (`1.5B` Fast or `3B` Accurate).
- **Insert-First Review Flow:** Your dictated text is inserted immediately into your app — then choose **As is** or **✨ Improve with AI** in the HUD to seamlessly undo and replace it in place.
- **3 Writing Styles:** Switch between *Natural*, *Professional*, and *Concise* tones.
- **Privacy First:** Runs 100% offline on your Mac and unloads idle models automatically to free unified memory.

### 🎬 Files, Video, Meetings & Watch Folder
- **Meeting Recorder:** Capture your microphone and Mac system audio simultaneously (Zoom, Google Meet, Telegram, YouTube) using native `ScreenCaptureKit` — no virtual audio drivers required.
- **Batch File & Video Queue:** Drop multiple audio or video files (`.mp4`, `.mov`, `.m4a`, `.mp3`, `.wav`, `.ogg`) for sequential transcription with optional Whisper English translation.
- **Timestamps & Multi-Format Export:** View clickable timestamped segments and export to `.txt`, `.md`, `.srt`, `.vtt`, and multi-page `.pdf`.
- **Local AI Analysis:** Generate **✨ Summary & Action Items** and ask follow-up questions (**Ask AI**) directly on any transcript offline.
- **Watch Folder:** Pick any folder on your Mac — new audio/video files dropped inside are automatically transcribed in the background and saved alongside in `.txt`, `.srt`, or `.md`.

### 📖 Dictionary, Voice Snippets & History
- **Voice Snippets:** Any dictionary entry with a replacement (e.g., `my email` → `name@domain.com`) expands automatically after dictation — works with or without AI enabled.
- **Searchable Local History & Stats:** Filter past dictations by text or app name, copy your last dictation from the menu bar, and track words dictated and time saved on the Overview tab.

---

## Requirements

- **macOS:** 14.0 (Sonoma) or later
- **Hardware:** Apple Silicon Mac (`arm64` — M1 / M2 / M3 / M4)

---

## Installation

### Option 1: Homebrew (Recommended)

```bash
brew tap r1sox/smoothsay https://github.com/r1soX/SmoothSay
brew install --cask smoothsay
```

### Option 2: Direct Download (.dmg)

1. Download the latest `SmoothSay-<version>-arm64.dmg` from [GitHub Releases](https://github.com/r1soX/SmoothSay/releases).
2. Open the `.dmg` and drag **SmoothSay.app** into `/Applications`.
3. Launch **SmoothSay** from `/Applications` and follow the 2-step Permissions guide (**Microphone** + **Accessibility**).
4. Download the recommended Whisper model (`Large v3 Turbo Q5_0`) inside the **Models** tab.

### First Launch Note (Open-Source Ad-Hoc Builds)

Because SmoothSay is distributed as a free open-source project without a paid Apple Developer ID notarization certificate, macOS Gatekeeper may show a warning on first launch. To open it:

- Open **System Settings → Privacy & Security** and click **Open Anyway**, **or**
- Run in Terminal:
  ```bash
  xattr -cr /Applications/SmoothSay.app
  ```

---

## Privacy & Security

- **100% Local Processing:** Speech recognition (`whisper.cpp`), local AI editing (`llama.cpp`), dictionary, and SQLite history stay strictly on your Mac.
- **Signed Auto-Updates:** Sparkle 2 verifies every release archive with an **EdDSA** cryptographic signature before installing.
- **Minimal Permissions:** Only **Microphone** and **Accessibility** are required for dictation (plus optional **Screen & System Audio Recording** only if you use the Meeting Recorder's system audio capture).

---

## Local Development

### Prerequisites

- Xcode with macOS 14+ SDK (Swift 6.0)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [SwiftLint](https://github.com/realm/SwiftLint):
  ```bash
  brew install xcodegen swiftlint
  ```

### Build & Test

```bash
# Generate the Xcode project and open it
xcodegen generate
open SmoothSay.xcodeproj

# Run strict linting and Swift Package unit tests
swiftlint lint --strict
swift test

# Run release automation script tests & validate changelog
python3 -m unittest discover -s scripts/release/tests -v
python3 scripts/release/extract_changelog.py --changelog CHANGELOG.md --validate-only
```

### Architecture

- `Sources/SmoothSayCore/` — Pure Swift 6 core package (`Hotkeys`, `Audio`, `STT`, `PostProcessing`, `Redaction`, `Injection`, `Storage`, `Orchestrator`, `Updates`) with 100 unit tests.
- `Sources/SmoothSayApp/` — Native macOS SwiftUI + AppKit shell (`MenuBar`, `HUD`, `Permissions`, `Window`, `Updates`).
- `.github/workflows/` — Automated CI (`ci.yml`) and tag-driven release pipeline (`release.yml`) publishing GitHub Releases + Sparkle `appcast.xml` via GitHub Pages.

---

## Release & Auto-Update Automation

SmoothSay uses `.github/workflows/release.yml` as the single source of truth for versions (`vMAJOR.MINOR.PATCH` or `vMAJOR.MINOR.PATCH-beta.N` tags on `main`):

1. **Sparkle 2 EdDSA Key:** Public key is stored in `Sources/SmoothSayApp/Resources/Info.plist` (`SUPublicEDKey`); private key is stored in GitHub Secret `SPARKLE_EDDSA_PRIVATE_KEY`.
2. **GitHub Pages Feed:** Releases automatically publish:
   - `https://r1sox.github.io/SmoothSay/appcast.xml`
   - `https://r1sox.github.io/SmoothSay/releases.json`
3. **Optional Apple Developer ID Notarization:** Automatically enabled if `APPLE_DEVELOPER_CERT_P12_BASE64`, `APPLE_DEVELOPER_CERT_PASSWORD`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_PRIVATE_KEY_P8` secrets are configured.
