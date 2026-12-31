# SmoothSay Changelog

All notable changes to SmoothSay are documented on this page and displayed directly inside the app under **Updates & Changelog**.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.5.1] - 2026-12-31

### Added
- **NVIDIA Parakeet TDT 0.6B v3 (INT8, ~640 MB):** new native in-process NVIDIA speech recognition engine powered by `sherpa-onnx` directly inside **Models & AI**. Supports Russian, English, and 23 more European languages with native punctuation, capitalization, timestamps, and automatic RAM unloading when switching between TinyASR, Parakeet, and Whisper.

## [1.5.0] - 2026-12-31

### Added
- **Dedicated About Tab:** moved app version, build info, system specs, GitHub, and website links out of Updates into its own **About** sidebar tab under System.
- **Unified Cross-Platform Releases (macOS + Windows):** starting with `v1.5.0`, macOS (`arm64 .dmg`) and native Windows x64 (`Pure Rust + GPUI .exe`) ship together in a single GitHub Release while keeping clean platform-specific changelogs and update channels.

### Changed
- **Cleaner Version History:** only the latest release is expanded by default — all older versions start collapsed automatically and expand on click.

## [1.4.0] - 2026-12-31

### Added
- **⚡ Ultra-Fast Local TinyASR Engine (EN / RU / UK, ~38 MB):** new on-device speech recognition option powered by Telegram's open-source INT4 Zipformer (Apache-2.0) directly inside **Models & AI**. Runs purely on Apple Silicon CPU (~60× real-time, ~120 ms per dictation, 3× lower RAM than Whisper Large v3 Turbo) — ideal for 8 GB Macs running alongside local Qwen AI.
- **Auto Language Detection (`TinyLID`), Dictionary Biasing & Timestamps:** supports automatic `EN`/`RU`/`UK` detection, SmoothSay custom dictionary context biasing, 150 ms VAD pre-roll to preserve sharp-onset first words, and timestamped segments across dictation, files/video, and speaker-labeled meetings (`[You]` / `[Other]`).
- **Automatic Local STT Engine Routing (`LocalSTTRouter`):** one-click switching between Whisper and TinyASR with automatic unloading of the inactive engine from memory.

## [1.3.0] - 2026-12-31

### Added
- **⚡ Inline Voice Command Mode:** highlight any text in any app, hold your dictation hotkey, and speak an editing instruction (*"Make this shorter and more polite"*, *"Translate to English"*, *"Format as bullet points"*) — local AI rewrites and replaces your selection in-place while preserving the original on error.
- **🎙️ Speaker-Labeled Meeting Recorder (`[You]` / `[Other]`):** captures your mic and Mac system audio (`48 kHz stereo` via `ScreenCaptureKit`) on separate tracks, filters speaker-to-mic acoustic bleed, and merges a clean chronological dialogue.
- **1-Click Meeting AI Templates:** dedicated **Summary**, **Action Items**, and **Follow-up Email** buttons for file & meeting transcripts, with Copy and Clear actions.
- **Complete UI/UX Redesign (Native macOS Pro + Studio):** unified emerald-accented design system, grouped 6-tab sidebar (*Workspace* / *System*), 4 focused Settings tabs, unified Models & AI hub (Whisper + Qwen LLM with disk usage and delete confirmations), Permissions setup sheet, and Beta-to-Stable rollback card.

### Changed
- **Refreshed Overview, Files & Meetings, and History & Dictionary:** auto-collapsing readiness bar, quick file drop strip, dedicated History & Dictionary tabs with native `⌘F` search, expandable Raw vs. AI diff, and a cleaner menu bar with "Last Dictation" submenu and working `⌘,`.

### Fixed
- **Floating HUD Glass & Shortcuts:** restored true `.ultraThinMaterial` glass with native drop shadow and smooth frame transitions, swallowed `1`/`2`/`3`/`Esc` review keys via `CGEventTap` so digits never leak into the active app, fixed Russian `"ИИ"` preview contrast, added hover states + `Esc` hint, and added Reduce Motion support.
- **Audio & macOS Reliability:** fixed `AVAudioEngine` `InstallTapOnNode` crash during background video/Bluetooth playback, eliminated meeting recording jitter/stuttering, fixed macOS "Quit & Reopen" blocking when the Permissions sheet was open, and fixed sticky custom hotkey recording.

## [1.2.0] - 2026-12-30

### Added
- **Smart Per-App AI Style (`Auto`):** Local AI now automatically adapts to the active app — *Professional* for Mail, *Concise* for IDEs/Terminal, and *Natural* for Messengers.
- **Keyboard Controls in Floating HUD:** Press **`1`** (As is), **`2`** (✨ Improve with AI), **`3`** (🌐 Translate RU↔EN), or **`Esc`** (Cancel) right from your keyboard while the HUD is open.
- **Richer Menu Bar Controls:** Quick switchers for Speech Language, AI Style, and Auto-Translate, a snippet preview on Copy Last Dictation, plus one-click **✨ Polish** and **🌐 Translate Last Dictation** to clipboard.
- **Files, Meetings & Hotkeys Polish:** Added a **Retry** button on failed queue items, **Open in Finder** and `.vtt`/`.pdf` formats for Watch Folder, a menu bar recording indicator while capturing a meeting, sidebar status dots, and standalone `F1`–`F12` custom shortcuts.

### Changed
- **Faster Apple Silicon Inference & 8 GB RAM Optimization:** Enabled `flash_attn` and dynamic `audio_ctx` in `whisper.cpp`, tuned `llama-server` flags (`--flash-attn`, `q8_0` KV cache, bounded `max_tokens`), faster idle RAM reclamation on 8 GB Macs, and offloaded meeting WAV encoding off the main thread.
- **Lower CPU/GPU Usage While Dictating:** Coalesced HUD audio-level redraws to ~20 Hz.

### Fixed
- **Security & Reliability:** Added a per-launch random `--api-key` for local `llama-server`, guarded `Cmd+Z` replacement against window focus changes, hardened `<transcript>` prompt delimiters, switched media/meeting buffer reads to safe `CMBlockBufferCopyDataBytes`, and added automatic default-mic fallback when Bluetooth headphones disconnect.
- **UI/UX Polish:** Added confirmation dialogs before clearing Dictionary or History, fixed the duplicate `✨` icon on Summary, localized HUD badges and About view, and auto-reset the "Copied" state in History.

## [1.1.1] - 2026-12-30

### Fixed
- **Recording Timer in Floating HUD:** Fixed the HUD capsule width calculation during recording so the elapsed timer (`0:00`) is always fully visible and never clipped.
- **English Online Release Notes:** Added a dedicated `releases.en.json` feed so even newly published updates appear in English inside Version History when the interface is set to English.

## [1.1.0] - 2026-12-30

### Added
- **Offline RU ↔ EN Voice Translation:**
  - Added a one-click **`🌐 EN` / `🌐 RU`** button right in the floating HUD next to **✨ Improve with AI** (direction is auto-detected from your speech) to replace the inserted text in place with a natural translation.
  - Added an **Auto-Translate** picker (`Off` / `→ English` / `→ Russian`) in both the menu bar and Settings so you can speak Russian and get polished English directly at your cursor (or vice versa) with zero extra clicks.

## [1.0.2] - 2026-12-30

### Changed
- **Faster Local AI Editor:** The local AI helper now warms up quietly in the background while you speak, so clicking **✨ Improve with AI** responds almost immediately instead of waiting for a cold server start.

### Fixed
- **More Reliable Microphone Startup:** SmoothSay now automatically retries microphone capture (and falls back to the default system input if needed) when macOS CoreAudio is momentarily busy during screen recording, calls, or AirPods switching.
- **Markdown Rendering in Version History:** Bold text, inline `code`, and links in release notes now render cleanly instead of showing raw Markdown syntax.

## [1.0.1] - 2026-12-30

### Added
- Full localization of in-app **Version History**: switching the app language to English displays English release notes (`CHANGELOG.en.md`), and switching to Russian displays Russian release notes (`CHANGELOG.md`).
- Russian repository documentation ([README.ru.md](README.ru.md)) with an `English · Русский` language switcher at the top.

## [1.0.0] - 2026-12-30

### Added
- **Meeting Recorder:** Record your microphone and Mac system audio simultaneously (Zoom, Google Meet, Telegram, YouTube) using native `ScreenCaptureKit` with zero virtual audio drivers — accessible right from the menu bar and automatically sent to transcription when stopped.
- **Watch Folder:** Pick any folder on your Mac and new audio/video files dropped inside are automatically transcribed in the background and saved alongside as `.txt`, `.srt`, or `.md`.
- **Custom Dictation Shortcuts:** Record any custom key + modifier combination (e.g. `⌥ Space` or `⌘ ⇧ D`) directly in Settings.

### Changed
- **SmoothSay 1.0.0 Stable Release:** Brings together fast offline `whisper.cpp` Metal dictation, 1-click local AI editing (`Qwen2.5`), 5 HUD animations, voice snippets, searchable history and stats, batch audio/video transcription with subtitle/PDF export, AI summaries & Q&A, audio ducking, and meeting recording.
- Updated [README.md](README.md) with full feature overview, comparison table, and installation guide.

## [0.1.0-beta.9] - 2026-12-30

### Added
- New **Files & Video** tab with batch queue transcription for multiple audio and video files (`.mp4`, `.mov`, `.m4a`, `.mp3`, `.wav`, `.ogg`).
- Segment timestamps and multi-format export to `.txt`, `.md`, `.srt`, `.vtt` subtitles, and `.pdf`.
- **✨ Summary & Action Items** button and **Ask AI** Q&A chat for any transcribed file, running 100% locally.
- **Translate speech to English** toggle using Whisper's built-in translation mode.

## [0.1.0-beta.8] - 2026-12-30

### Added
- **Auto-duck system volume** for music and videos while dictating, restoring original volume automatically afterwards.
- **Drag-and-drop audio file transcription** (`.m4a`, `.mp3`, `.wav`, `.ogg`).
- **Search bar** for dictation history and target app names in Dictionary & History.
- **AI writing styles** for the local AI editor: *Natural*, *Professional*, and *Concise*.

### Changed
- In **Insert & Ask in HUD** mode, dictated text is now inserted immediately, letting you keep it as-is or replace it in place with one click on **✨ Improve with AI**.

## [0.1.0-beta.7] - 2026-12-30

### Added
- **5 HUD recording animations** (*Classic Bars*, *Fluid Wave*, *Voice Orb*, *Pulse Dots*, *Spectrum*) with a live animated preview in Settings.
- **HUD screen position** (*Bottom Center* / *Top Center*) and **recording duration timer** inside the capsule.
- **Dictation usage stats** on the Overview tab (words today, total words, dictations count, and estimated time saved).
- **Voice snippets:** Dictionary entries with a replacement expand automatically right after dictation.

## [0.1.0-beta.6] - 2026-12-30

### Added
- **1-Click Local AI Editor:** Automatically downloads `llama-server` and a compact `Qwen2.5` model with zero server or API key setup.
- **Launch at Login**, **microphone selector** with automatic fallback, **start/stop recording sound cues**, and **Copy Last Dictation** in the menu bar.

### Changed
- Full HUD localization matching the selected app interface language (Russian and English).
- Removed real-time HUD captions and the extra macOS Speech Recognition permission.

## [0.1.0-beta.5] - 2026-12-30

### Fixed
- Fixed floating HUD capsule sizing and single-line alignment after dictation finishes.

## [0.1.0-beta.4] - 2026-12-30

### Added
- Language selector for live HUD captions (Russian / English / Off) independent of the macOS system language.

## [0.1.0-beta.3] - 2026-12-30

### Added
- Instant word-by-word live preview in the HUD while speaking.

### Fixed
- Fixed an Apple Silicon Metal crash during speech transcription.
- Fixed a crash when quitting the app or restarting after an auto-update.

## [0.1.0-beta.2] - 2026-12-30

### Added
- Native macOS SmoothSay app icon for Finder, Spotlight, and the About screen.

## [0.1.0-beta.1] - 2026-12-30

### Added
- Initial public beta of SmoothSay: fast offline Russian & English dictation (`whisper.cpp`), native settings window, floating HUD, personal dictionary, dictation history, and Sparkle 2 auto-updates.
