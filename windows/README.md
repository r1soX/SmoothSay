# SmoothSay for Windows (Tauri v2 + Rust)

Native, 100% offline voice dictation, Voice Command Mode, and speaker-labeled meeting workspace for **Windows 10/11 (x64 & ARM64)**.

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full macOS → Windows API mapping and milestone roadmap.

## Prerequisites (Windows 10/11)

1. **Rust** (stable, edition 2021/2024): https://rustup.rs
2. **Node.js 20+** (LTS): https://nodejs.org
3. **Visual Studio Build Tools 2022** with *"Desktop development with C++"* workload
4. **WebView2 Runtime** (pre-installed on Windows 11)

## Local Development

```powershell
cd windows

# 1. Install frontend dependencies
npm install

# 2. Run pure-Rust core unit tests (works on Windows, macOS, and Linux)
cargo test --manifest-path crates/smoothsay-core/Cargo.toml

# 3. Launch Tauri dev app (hot-reload React + Rust backend)
npm run tauri dev

# 4. Build Windows installers (.exe NSIS + .msi)
npm run tauri build
```

## Versioning & Releases

Never hand-edit release versions in `package.json`, `Cargo.toml`, or `tauri.conf.json`.
All release builds are triggered by Git tags (`vMAJOR.MINOR.PATCH`) on `main` via `.github/workflows/release.yml`, which builds **both macOS and Windows** installers and publishes them together in the same GitHub Release.
