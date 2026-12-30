# SmoothSay Changelog

All notable changes to SmoothSay are documented on this page and displayed directly inside the app under **Updates & Changelog**.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.3.0-beta.4] - 2026-12-31

### Fixed
- **Clean, Glitch-Free Meeting System Audio:** switched `ScreenCaptureKit` capture to native `48 kHz stereo` with `AudioBufferList` extraction and contiguous track appending (eliminating stuttering/quiet YouTube & Zoom audio), plus acoustic-bleed deduplication when Mac speakers leak into the mic.

## [1.3.0-beta.3] - 2026-12-31

### Fixed
- **Crash starting meeting recording or dictation during background video / Bluetooth playback:** `AVAudioEngineAdapter` now installs the input tap with `format: nil` and lazily adapts `AVAudioConverter` to the live hardware buffer format, eliminating `NSException` aborts in `AVAudioEngineGraph::InstallTapOnNode`.

## [1.3.0-beta.2] - 2026-12-31

### Added
- **⚡ Inline Voice Command Mode:** highlight any text in any app, hold your dictation hotkey, and speak an editing instruction (*"Make this shorter and more polite"*, *"Translate to English"*, *"Format as bullet points"*) — local AI transforms and replaces the selection in-place.
- **🎙️ Speaker-Labeled Meeting Transcripts (`[You]` / `[Other]`):** Meeting Recorder now captures your mic and Mac system audio on separate tracks and merges them into a chronological speaker-labeled dialogue.
- **1-Click Meeting AI Templates:** dedicated **Summary**, **Action Items**, and **Follow-up Email** buttons for file & meeting transcripts, with Copy and Clear actions.

### Fixed
- **macOS Quit & Reopen After Permissions:** fixed an issue where the open "macOS Permissions" sheet prevented macOS System Settings from restarting SmoothSay after granting permissions.

## [1.3.0-beta.1] - 2026-12-30

### Added
- **Complete UI/UX Redesign (Native macOS Pro + Studio):** unified design system with SmoothSay's adaptive emerald accent, clean hairline cards, and refined Dark & Light mode contrast.
- **Grouped 6-Tab Sidebar:** *Workspace* (Overview, Files & Meetings, History & Dictionary) and *System* (Models & AI, Settings, Updates). Permissions moved into a dedicated setup sheet with optional Screen Recording status.
- **4 Focused Tabs in Settings:** *Dictation*, *AI & Translation*, *HUD* (frosted-glass preview over a desktop backdrop, 5 visual animation tiles, and a "Preview on Screen" button), and *General*.
- **Unified Models & AI Hub:** manage both Whisper speech models and local Qwen AI models in one place with total disk usage, "Reveal in Finder", direct 1.5B/3B switching, and delete confirmation dialogs.
- **Beta Build Rollback to Stable:** beta builds now show a dedicated one-click card in Updates to switch back to Stable and open the latest stable release.

### Changed
- **Cleaner Overview Dashboard:** auto-collapsing readiness bar, interactive stats with a first-run prompt, and a compact Quick Drop Strip that routes files directly to Files & Meetings.
- **Files & Meetings + History & Dictionary:** segmented workspaces, `LazyVStack` rendering, native `⌘F` history search, expandable Raw vs. AI diff, preserved Q&A question text, and Copy buttons on AI answers.
- **Decluttered Menu Bar:** grouped "Last Dictation" submenu, AI Editor toggle, native SF Symbols, and working `⌘,` Settings shortcut.

### Fixed
- **Floating HUD Glass & Shortcuts:** restored true `.ultraThinMaterial` glass with native drop shadow and smooth frame animations, swallowed `1`/`2`/`3`/`Esc` review keys via `CGEventTap` so digits never leak into the active app, fixed dimmed Russian `"ИИ"` preview contrast, added hover states + `Esc` hint, and added Reduce Motion support.
- **Custom Hotkey Recorder:** cancels automatically on outside clicks / focus loss and displays an inline hint for bare keys without modifiers.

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
