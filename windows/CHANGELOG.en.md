# SmoothSay for Windows Changelog

All notable changes to SmoothSay for Windows x64 (Pure Rust + GPUI).

## [1.0.0-beta.1] - 2026-12-31

### Added
- Native Windows x64 app built in Pure Rust + GPUI (Direct3D 11 + DirectWrite, zero WebView2/Electron).
- Dual offline STT engines: **TinyASR** (38 MB, ultra-fast) and **whisper.cpp** (`Large v3 Turbo` and more).
- Built-in local AI editor powered by **llama-server.exe + Qwen2.5** (no external Ollama required), plus Ollama and OpenAI-compatible API support.
- **Oval floating HUD** with 5 voice-reactive animations (60–120 FPS), live **AI + Raw** preview card, and global `1 / 2 / 3 / Esc` review shortcuts.
- **Inline Voice Edit** for rewriting or translating highlighted text in any Windows app.
- Offline audio/video file transcription (WAV, MP3, M4A, MP4, OGG, FLAC), TXT/MD/SRT/VTT export, and 1-click AI templates (Summary, Action Items, Follow-up Email).
- System tray integration, configurable close behavior, keyboard & mouse hotkeys (Mouse 4/5/Middle), and standalone NSIS `.exe` installer (`C:\SmoothSay`).
