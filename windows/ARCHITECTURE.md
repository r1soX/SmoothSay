# SmoothSay for Windows — Architecture & Feature Parity Blueprint

SmoothSay for Windows lives in `windows/` as a **Tauri v2 (Rust + React/TypeScript)** desktop application sharing the same product design, prompts, model catalog, and unified GitHub Release pipeline as SmoothSay for macOS.

## Directory Layout

```text
windows/
├── ARCHITECTURE.md          # This document (macOS → Windows API mapping & roadmap)
├── README.md                # Windows local setup & build instructions
├── package.json             # React 19 + TypeScript + Vite 6 + Tauri v2 CLI
├── vite.config.ts           # Vite dev/build config for Tauri
├── tsconfig.json
├── index.html
├── src/                     # React + TypeScript UI (Native Pro + Studio theme)
│   ├── lib/tauri.ts         # Typed Tauri IPC bridge (with browser preview fallback)
│   ├── styles/theme.css     # Emerald #10B981 dark/light design tokens
│   └── App.tsx              # 6-tab grouped sidebar + bilingual RU/EN shell
├── crates/
│   └── smoothsay-core/      # Pure Rust core (0 GUI deps, 100% unit-tested on any OS)
│       └── src/
│           ├── domain.rs    # Core enums & DTOs matching SmoothSayCore (Swift)
│           ├── prompts.rs   # RU/EN AI prompts, per-app styles, Voice Command, Meeting templates
│           ├── snippets.rs  # Unicode-aware voice snippet expander
│           ├── redactor.rs  # Secret redactor (API keys, JWT, URLs, credentials)
│           ├── storage.rs   # SQLite (rusqlite bundled) dictionary & history store
│           ├── models.rs    # STT (TinyASR 38 MB + Whisper) & Qwen2.5 LLM catalog
│           ├── meeting.rs   # Dual-track [You]/[Other] transcript merger & bleed dedup
│           ├── exporter.rs  # .txt, .md, .srt, .vtt transcript exporter
│           └── platform.rs  # OS adapter traits (Hotkeys, Audio, TextInjection, Selection)
└── src-tauri/               # Tauri v2 desktop binary & Windows native adapters
    ├── Cargo.toml
    ├── tauri.conf.json      # App config, Mica/Acrylic HUD window, NSIS/MSI bundles
    ├── capabilities/default.json
    └── src/
        ├── main.rs          # Desktop entry point
        ├── lib.rs           # Tauri app builder & state wiring
        ├── commands.rs      # IPC commands exposed to React frontend
        └── platform/        # Windows-only Win32/WASAPI/UIA adapters + non-Windows stub
```

## macOS → Windows Subsystem Mapping

| SmoothSay Subsystem | macOS Implementation (`Sources/`) | Windows Implementation (`windows/`) |
| :--- | :--- | :--- |
| **Global Hotkeys (Hold / Double-Tap)** | `CGEventTap` (`CGEventTapAdapter.swift`) | `SetWindowsHookExW(WH_KEYBOARD_LL)` (`windows-rs`) |
| **Microphone Capture (16 kHz Mono)** | `AVAudioEngine` (`AVAudioEngineAdapter.swift`) | **WASAPI** capture + linear resampler (`cpal` / `windows-rs`) |
| **System Audio for Meetings** | `ScreenCaptureKit` 48 kHz stereo | **WASAPI Loopback** (`AUDCLNT_STREAMFLAGS_LOOPBACK`) — no virtual drivers |
| **Text Injection & Clipboard Safety** | `AXUIElement` + `NSPasteboard` + `CGEvent` `⌘V` | `SendInput` (`Ctrl+V`) + Win32 Clipboard backup/restore |
| **Voice Command Selected Text** | `AXSelectedTextAttribute` | **Windows UI Automation** (`IUIAutomationTextPattern`) + `Ctrl+C` fallback |
| **Active App Detection (`Auto` Tone)** | `NSWorkspace.frontmostApplication` | `GetForegroundWindow` + `QueryFullProcessImageNameW` |
| **Ultra-Fast Local STT (38 MB CPU)** | `Vendor/tinyasr.xcframework` | Native Rust **`tinyasr`** crate (`dkaraush/tinyasr`, Apache-2.0) |
| **High-Accuracy Local STT** | `whisper.xcframework` (Metal) | `whisper.cpp` (`whisper-rs`, Vulkan / CUDA / AVX2 CPU) |
| **Local AI (`Qwen2.5` 1.5B/3B)** | `llama-server` on loopback | `llama-server.exe` (Vulkan / CUDA / CPU) on `127.0.0.1` |
| **Floating Glass HUD (`1`/`2`/`3`/`Esc`)** | `NSPanel` `.ultraThinMaterial` | Frameless always-on-top Tauri window (Windows 11 Mica/Acrylic) |
| **Storage (Dictionary & History)** | SQLite3 (`DictionaryAndHistoryStore`) | SQLite3 (`rusqlite` bundled, `%LOCALAPPDATA%\SmoothSay\`) |
| **Auto-Updates** | Sparkle 2 (`appcast.xml` EdDSA) | `tauri-plugin-updater` (`latest.json` Ed25519) |
| **Packaging & Distribution** | `.dmg` + `.zip` + Homebrew Cask | `.exe` (NSIS) + `.msi` + WinGet (planned) |

## Implementation Milestones

- **M0 — Foundation & Dual-Platform Release Pipeline (Done):**
  - `windows/` workspace, `smoothsay-core` Rust crate with unit tests, Tauri v2 shell, React 6-tab bilingual UI, `windows-ci.yml`, and dual-platform `release.yml`.
- **M1 — End-to-End Windows Dictation MVP:**
  - Wire `WASAPI` mic capture, `WH_KEYBOARD_LL` hotkey hook, `tinyasr` Rust crate (`en-ru-uk.tzf`), `SendInput` paste injection, and system tray.
- **M2 — Floating HUD, Local AI (`llama-server.exe`), & Voice Command Mode:**
  - Frameless translucent HUD with `1`/`2`/`3`/`Esc`, `Qwen2.5` 1-click download & loopback server, UI Automation selected-text capture.
- **M3 — Dual-Track Meetings (`WASAPI Loopback`), Files Queue & Whisper GPU:**
  - Separate mic + WASAPI loopback tracks merged via `smoothsay-core::meeting`, batch file queue, `whisper-rs` (Vulkan/CUDA), and `tauri-plugin-updater`.
