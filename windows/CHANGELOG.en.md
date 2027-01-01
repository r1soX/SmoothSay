# SmoothSay for Windows Changelog

All notable changes to SmoothSay for Windows x64 (Pure Rust + GPUI).

## [Unreleased]

## [1.5.3] - 2027-01-01

### Changed
- **San Francisco (`SF Pro Text`) Typography:** switched the Windows GPUI interface to embedded `SF Pro Text` (Regular + Semibold) for visual parity with the macOS app.

## [1.5.2] - 2027-01-01

### Added
- **Launch at Login Startup Mode:** under **Settings → General**, enabling Launch at Login now lets you choose between **Minimized to tray** (`--minimized`, default) and **Open window**. When started minimized, hotkeys, dictation, and the floating HUD work immediately while clicking the tray icon opens the window on demand.

## [1.5.1] - 2026-12-31

### Added
- **NVIDIA Parakeet TDT 0.6B v3 (INT8, ~640 MB):** native in-process NVIDIA speech recognition engine powered by `sherpa-onnx` directly inside **Models & AI**. Supports Russian, English, and 23 more European languages with automatic punctuation, capitalization, timestamps, and automatic RAM unloading when switching with TinyASR or Whisper.

## [1.5.0] - 2026-12-31

### Added
- **First Stable Unified Windows x64 Release (`v1.5.0`):** ships alongside macOS as a 100% native Pure Rust + GPUI app (Direct3D 11 + DirectWrite, zero WebView2/Electron) with standalone NSIS `.exe` installer.
- **Dedicated About tab** in the sidebar (matching macOS) with app icon, version/build metadata, system info, and GitHub/website links.
- **In-app updater with Stable / Beta channels:** checks GitHub Releases automatically, downloads `.exe` with a progress bar, stops `llama-server`, and launches the upgrade in 1 click.

### Changed
- **Auto-collapsed Version History:** only the latest release is expanded by default, keeping older versions neatly collapsed until clicked.

## [1.0.0-beta.3] - 2026-12-31

### Added
- Real Windows update checking (`win-v*` GitHub Releases) with live status and 1-click in-app **Download & Install** upgrade flow.
- **Stable / Beta** release channel switcher matching macOS SmoothSay.
- Dedicated **About** tab in the sidebar (matching macOS).
- Older releases in **Version History** now stay collapsed by default, keeping only the latest version expanded.

## [1.0.0-beta.2] - 2026-12-31

### Fixes & Improvements
- Anchored the `1 / 2 / 3 / Esc` review HUD to the exact same top/bottom baseline as the recording pill so it no longer jumps upward.
- Removed the faint DWM glass rectangle behind the oval HUD (`WS_POPUP` + `DWMNCRP_DISABLED` + `DWMSBT_NONE`).
- Native wrapped Markdown (`StyledText`) in Version History and collapsible release cards with **Current / Stable / Beta** badges.
- Added strict language lock and automatic retry guard against Qwen2.5 CJK character leaks.

## [1.0.0-beta.1] - 2026-12-31

### Added
- Native Windows x64 app built in Pure Rust + GPUI (Direct3D 11 + DirectWrite, zero WebView2/Electron).
- Dual offline STT engines: **TinyASR** (38 MB, ultra-fast) and **whisper.cpp** (`Large v3 Turbo` and more).
- Built-in local AI editor powered by **llama-server.exe + Qwen2.5** (no external Ollama required), plus Ollama and OpenAI-compatible API support.
- **Oval floating HUD** with 5 voice-reactive animations (60–120 FPS), live **AI + Raw** preview card, and global `1 / 2 / 3 / Esc` review shortcuts.
- **Inline Voice Edit** for rewriting or translating highlighted text in any Windows app.
- Offline audio/video file transcription (WAV, MP3, M4A, MP4, OGG, FLAC), TXT/MD/SRT/VTT export, and 1-click AI templates (Summary, Action Items, Follow-up Email).
- System tray integration, configurable close behavior, keyboard & mouse hotkeys (Mouse 4/5/Middle), and standalone NSIS `.exe` installer (`C:\SmoothSay`).
