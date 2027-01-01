<div align="center">

<img src="Sources/SmoothSayApp/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" alt="SmoothSay App Icon" width="120" height="120" />

# SmoothSay

**English** · [Русский](README.ru.md)

### Speak anywhere. Edit selected text with your voice. Record speaker-labeled meetings.
**100% offline on macOS (Apple Silicon) & Windows (x64 Beta) — zero cloud, zero subscriptions, open-source MIT.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-111827?style=flat-square&logo=apple&logoColor=white)](https://github.com/r1soX/SmoothSay/releases)
[![Windows x64](https://img.shields.io/badge/Windows-10%2F11%20x64%20(Beta)-0078D4?style=flat-square&logo=windows&logoColor=white)](https://github.com/r1soX/SmoothSay/releases)
[![Swift 6](https://img.shields.io/badge/macOS-Swift%206-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Pure Rust + GPUI](https://img.shields.io/badge/Windows-Rust%20%2B%20GPUI-DEA584?style=flat-square&logo=rust&logoColor=white)](windows/Cargo.toml)
[![Latest Release](https://img.shields.io/github/v/release/r1soX/SmoothSay?include_prereleases&style=flat-square&color=10B981)](https://github.com/r1soX/SmoothSay/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)
[![Boosty](https://img.shields.io/badge/Support-Boosty-F15F2C?style=flat-square)](https://boosty.to/r1soX)

[![Download macOS (.dmg)](https://img.shields.io/badge/Download%20macOS%20(v1.5.1)-.dmg-10B981?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/r1soX/SmoothSay/releases/download/v1.5.1/SmoothSay-1.5.1-arm64.dmg)
[![Download Windows x64 (.exe)](https://img.shields.io/badge/Download%20Windows%20x64%20(v1.5.3)-.exe-0078D4?style=for-the-badge&logo=windows&logoColor=white)](https://github.com/r1soX/SmoothSay/releases/download/win-v1.5.3/SmoothSay-1.5.3-windows-x64-setup.exe)

[Website](https://r1sox.github.io/SmoothSay/) · [All Releases](https://github.com/r1soX/SmoothSay/releases) · [macOS Changelog](CHANGELOG.en.md) · [Windows Changelog](windows/CHANGELOG.en.md) · [Report an Issue](https://github.com/r1soX/SmoothSay/issues) · [Support Project](https://boosty.to/r1soX)

<br />

<img src="assets/screenshots/en/overview.png" alt="SmoothSay Overview" width="820" />

</div>

---

## What Makes SmoothSay Different?

Most macOS dictation tools either lock basic features behind **$15–30/mo subscriptions**, upload your private voice to the cloud, or force you to configure local servers by hand. **SmoothSay** gives you a native SwiftUI voice workspace that runs **100% locally on your Mac**:

> **🚀 Three Local STT Engines: `TinyASR` (38 MB) + `NVIDIA Parakeet TDT 0.6B v3` + `whisper.cpp` Metal**  
> Pick **`TinyASR Ultra-Fast`** (~38 MB, ~120 ms CPU) for instant dictations on 8 GB machines, **`NVIDIA Parakeet TDT 0.6B v3`** (~640 MB INT8, RU/EN + 23 European languages with native punctuation via in-process `sherpa-onnx`), or **`Whisper Large v3 Turbo`** for heavy noise and mixed languages — switching in 1 click automatically unloads inactive models from RAM.

> **⚡ Inline Voice Command Mode (Edit Any Text With Your Voice)**  
> Highlight any text in Mail, Telegram, Slack, Notion, or Xcode → hold your hotkey → say *"Make this shorter and more polite"*, *"Translate to English"*, or *"Format as bullet points"*. Local AI transforms and replaces your selection in-place — **zero cloud, zero copy-pasting**.

> **🎙️ Speaker-Labeled Meetings (`[You]` / `[Other]`) Without Meeting Bots**  
> Captures your mic and Mac system audio (Zoom, Google Meet, Telegram, YouTube) on **separate synchronized tracks** via native `ScreenCaptureKit` — no virtual audio drivers, no awkward bots joining your call. Generates a chronological `[You]` / `[Other]` dialogue plus 1-click **Summary**, **Action Items**, and **Follow-up Email**.

---

## SmoothSay vs. Paid Alternatives

| Capability | SmoothSay | Wispr Flow / Superwhisper / MacWhisper Pro |
| :--- | :---: | :---: |
| **Offline Dual-Engine STT (`whisper.cpp` Metal + `TinyASR` 38 MB CPU)** | Free & Unlimited | Paid Pro / Subscription |
| **⚡ Inline Voice Command Editing (Anywhere on macOS)** | **100% Offline & Free** | Cloud-only / $15+/mo |
| **🎙️ Dual-Track Meeting Recorder (`[You]` / `[Other]`)** | **Included (No Drivers/Bots)** | $15–30/mo or Pro Tier |
| **1-Click Local AI Editor (`Qwen2.5` via `llama.cpp`)** | **Included (Zero Setup)** | BYO API / Paid |
| **Offline RU ↔ EN Voice Translation** | **Included** | Cloud / Paid |
| **Smart Per-App AI Style (`Auto`: Mail / IDE / Chat)** | **Included** | Subscription |
| **Batch Audio/Video Queue + Watch Folder (`.txt`, `.md`, `.srt`, `.vtt`, `.pdf`)** | **Included** | Paid Pro Tier |
| **Frosted-Glass HUD (`1`/`2`/`3`/`Esc` Keyboard Controls + 5 Animations)** | **Included** | Limited |
| **Cloud Tracking / Voice Uploads** | **None (100% Local)** | Often Cloud-Required |

---

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/screenshots/en/models-and-ai.png" alt="Models & AI Hub (Whisper, TinyASR, NVIDIA Parakeet, Qwen)" />
      <br />
      <sub><b>Models &amp; AI: Whisper, TinyASR (38 MB), NVIDIA Parakeet &amp; Qwen2.5</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/screenshots/en/settings-hud.png" alt="Floating HUD Appearance & Settings" />
      <br />
      <sub><b>Floating HUD, 5 Voice-Reactive Animations &amp; Preview</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="assets/screenshots/en/files-and-video.png" alt="Files, Video & Meeting Recorder" />
      <br />
      <sub><b>Files, Meetings (<code>[You]</code> / <code>[Other]</code>) &amp; Watch Folder</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/screenshots/en/updates.png" alt="Updates & Collapsible Version History" />
      <br />
      <sub><b>Stable / Beta Release Channels &amp; Version History</b></sub>
    </td>
  </tr>
</table>

---

## Core Capabilities

### 🎙️ Instant Global Dictation & Voice Commands
- **Two Local STT Engines (1-Click Switch):**
  - **`TinyASR Ultra-Fast` (EN / RU / UK, ~38 MB):** Telegram's Apache-2.0 INT4 Zipformer running purely on Apple Silicon CPU (~60× real-time, ~120 ms per phrase, 3× less RAM) with automatic language detection (`TinyLID`), dictionary context biasing, and timestamps.
  - **`whisper.cpp` Metal (`Large v3 Turbo`, `Medium`, `Small`, `Base`):** GPU-accelerated with `flash_attn` and dynamic `audio_ctx` for maximum accuracy in noisy rooms and heavy RU+EN code-switching.
  - Switching engines automatically unloads the inactive one from RAM.
- **Inline Voice Command Mode:** Select text in any macOS app, hold your hotkey, and speak an editing instruction — local AI rewrites and replaces the selection in-place (and preserves your original text if AI is unavailable).
- **Flexible Hotkeys:** Hold or double-tap `Right Option`, `Left Option`, `Fn / 🌐`, standalone `F1`–`F12`, or any custom modifier shortcut (`⌥ Space`, `⌘ ⇧ D`).
- **Safe Clipboard & Audio Comfort:** Preserves multi-UTI clipboard items (images, rich text), falls back automatically when Bluetooth headphones disconnect, and ducks music/video volume while dictating.

### 🪟 Frosted-Glass Floating HUD
- **Keyboard-First Review:** Insert raw speech immediately, then press **`1`** (*As is*), **`2`** (*Improve with AI*), **`3`** (*Translate RU↔EN*), or **`Esc`** (*Cancel*) — review keys are intercepted cleanly and never leak into your active app.
- **5 Voice-Reactive Animations:** *Classic Bars*, *Fluid Wave*, *Voice Orb*, *Pulse Dots*, and *Spectrum* — with a live desktop-backdrop preview, an on-screen test button, and macOS Reduce Motion support.
- **Bilingual Live UI:** Instant Russian ↔ English switching across every screen, menu bar item, HUD badge, and Version History without restarting.

### ✨ 1-Click Local AI & Offline Translation
- **Unified Models & AI Hub:** Download, switch (`Whisper`, `TinyASR 38 MB`, and `Qwen2.5 1.5B` Fast / `3B` Accurate), inspect total disk usage, reveal files in Finder, and manage all local speech and LLM models in one place.
- **Smart Per-App AI Style (`Auto`):** Automatically uses *Professional* in Mail, *Concise* in IDEs/Terminal, and *Natural* in Messengers — or pick your own fixed style.
- **Offline RU ↔ EN Translation:** Speak in Russian and get idiomatic English (or vice versa) with one click in the HUD or hands-free via Auto-Translate.
- **8 GB Mac Friendly:** Tuned `llama-server` flags (`--flash-attn`, `q8_0` KV cache) and automatic idle RAM unloading (90s on 8 GB Macs).

### 🎬 Meetings, Files & Watch Folder
- **Speaker-Labeled Meeting Recorder:** Records mic + Mac system audio on separate tracks and merges them into a chronological `[You]` / `[Other]` dialogue automatically.
- **1-Click Meeting AI Templates:** Generate **Summary**, **Action Items**, or a ready-to-send **Follow-up Email**, or ask custom follow-up questions (**Ask AI**) offline.
- **Batch Queue & Watch Folder:** Drop `.mp4`, `.mov`, `.m4a`, `.mp3`, `.wav`, or `.ogg` files (or point Watch Folder at any directory) and export `.txt`, `.md`, `.srt`, `.vtt`, or multi-page `.pdf`.

### 📖 History, Dictionary & Voice Snippets
- **Tabbed History & Dictionary (`⌘F`):** Fast `LazyVStack` browsing, expandable *Raw vs. AI* diff comparison, and instant search across dictations, apps, and custom terms.
- **Voice Snippets:** Define replacements (e.g., `my email` → `name@domain.com`) that expand automatically after dictation — even without AI enabled.

---

## Installation

### macOS (Apple Silicon `M1`–`M4`, macOS 14.0+)

#### Option 1: Homebrew (Recommended)

```bash
brew tap r1sox/smoothsay https://github.com/r1soX/SmoothSay
brew install --cask smoothsay
```

#### Option 2: Direct Download (`.dmg`)

1. Download [**SmoothSay-1.5.1-arm64.dmg**](https://github.com/r1soX/SmoothSay/releases/download/v1.5.1/SmoothSay-1.5.1-arm64.dmg) directly (or pick any version on [GitHub Releases](https://github.com/r1soX/SmoothSay/releases)).
2. Drag **SmoothSay.app** into `/Applications` and launch it.
3. Complete the quick Permissions sheet (**Microphone** + **Accessibility**; optional **Screen Recording** for Meeting Recorder system audio).
4. Download **`TinyASR Ultra-Fast (38 MB)`** or **`Large v3 Turbo (Q5_0)`** in **Models & AI**.

<details>
<summary><b>macOS first launch note (free open-source ad-hoc builds)</b></summary>

Because SmoothSay is distributed as a free open-source app without a paid Apple Developer ID certificate, macOS Gatekeeper may ask for confirmation on first launch. To open it:
- Go to **System Settings → Privacy & Security** and click **Open Anyway**, **or**
- Run in Terminal:
  ```bash
  xattr -cr /Applications/SmoothSay.app
  ```

</details>

### Windows (10 / 11 x64 — Pure Rust + GPUI)

1. Download [**SmoothSay-1.5.3-windows-x64-setup.exe**](https://github.com/r1soX/SmoothSay/releases/download/win-v1.5.3/SmoothSay-1.5.3-windows-x64-setup.exe) directly (or view all versions on [GitHub Releases](https://github.com/r1soX/SmoothSay/releases)).
2. Run the NSIS installer (default folder `C:\SmoothSay` — portable data, models, and local `llama-server` live right beside the app).
3. Download **`TinyASR Ultra-Fast (38 MB)`** or **`Whisper Large v3 Turbo`** in **Models & AI**.
4. Built-in updater supports **Stable** and **Beta** channels with 1-click `.exe` installation.

> **Pure Native Windows Architecture:** Zero Electron, zero WebView2, zero Node.js — built in **Pure Rust + GPUI (Direct3D 11 + DirectWrite)** with WASAPI audio, 120 FPS oval floating HUD (`1`/`2`/`3`/`Esc`), global keyboard & mouse hotkeys, system tray mode, and 1-click local `llama-server` + `Qwen2.5`.

---

## Privacy & Security

- **100% Local Processing:** Speech recognition (`whisper.cpp` & `TinyASR`), local AI (`llama-server` on loopback with per-launch random `--api-key`), dictionary, and SQLite history stay strictly on your Mac.
- **Signed Sparkle 2 Updates:** Every release archive is verified with an **EdDSA** signature before installation, with optional **Beta** channel previews and one-click **Rollback to Stable**.
- **Minimal Permissions:** Only **Microphone** and **Accessibility** are required for dictation (plus optional **Screen & System Audio Recording** for Meeting Recorder).

---

## Local Development

```bash
# Install build & lint tools
brew install xcodegen swiftlint

# Generate Xcode project
xcodegen generate && open SmoothSay.xcodeproj

# Run strict linting, 123 Swift unit tests, and release script tests
swiftlint lint --strict
swift test
python3 -m unittest discover -s scripts/release/tests -v
```

- `Sources/SmoothSayCore/` — Pure Swift 6 core package (`Hotkeys`, `Audio`, `STT`, `PostProcessing`, `Redaction`, `Injection`, `Storage`, `Orchestrator`, `Updates`) with **123 unit tests**.
- `Sources/SmoothSayApp/` — Native macOS SwiftUI + AppKit app (`DesignSystem`, `MenuBar`, `HUD`, `Permissions`, `Window`, `Updates`).
- `windows/` — Native Windows x64 workspace in **Pure Rust + GPUI** (`crates/tinyasr`, `crates/smoothsay-core`, `app/`, NSIS installer in `packaging/installer.nsi`). Independently versioned via `win-v*` tags.

---

## Support SmoothSay

If SmoothSay saves you time every day, consider starring the repo ⭐ or supporting development on [Boosty](https://boosty.to/r1soX).

Licensed under the [MIT License](LICENSE). Created by [r1soX](https://github.com/r1soX).
