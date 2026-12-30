# SmoothSay

Offline macOS menu bar voice dictation app for Apple Silicon (`macOS 14.0+`) powered by `whisper.cpp`.

## Features

- **Offline Speech-to-Text:** Fast Russian and English dictation on Apple Silicon (`arm64`) — your voice never leaves your Mac.
- **Push-to-Talk Hotkeys:** Configurable dictation key (`Right Option`, `Left Option`, or `Fn / 🌐`).
- **Live Floating HUD:** Minimal floating indicator showing real-time transcription while recording.
- **Personal Dictionary & History:** Custom vocabulary terms and quick copy access to recent dictations.
- **Auto-Updates & Changelog:** Built-in Sparkle 2 updates (`stable` and `beta` channels) and an in-app release history viewer.

## Requirements

- **OS:** macOS 14.0 (Sonoma) or later
- **Architecture:** Apple Silicon (`arm64`)

## Installation

1. Download the latest `SmoothSay-<version>-arm64.dmg` from [GitHub Releases](https://github.com/r1soX/SmoothSay/releases).
2. Open the `.dmg` and drag `SmoothSay.app` into `/Applications`.
3. Launch SmoothSay from `/Applications`.

### First Launch on Ad-Hoc Signed Releases

Until an Apple Developer ID certificate is configured for notarization, macOS Gatekeeper may block the first launch of downloaded builds. To allow SmoothSay to run:

- Open **System Settings → Privacy & Security** and click **Open Anyway**, **or**
- Clear the quarantine attribute in Terminal:
  ```bash
  xattr -cr /Applications/SmoothSay.app
  ```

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

# Lint and run Swift unit tests
swiftlint lint --strict
swift test

# Run release automation script tests
python3 -m unittest discover -s scripts/release/tests -v
```

## Release & Auto-Update Setup

SmoothSay uses `.github/workflows/release.yml` to build, sign, package, publish GitHub Releases, and deploy `appcast.xml` + `releases.json` to GitHub Pages.

### 1. Generate a Sparkle 2 EdDSA Keypair

1. Run Sparkle's `generate_keys` tool (included in the [Sparkle release archive](https://github.com/sparkle-project/Sparkle/releases) under `bin/generate_keys`).
2. Copy the generated **public** key into `Sources/SmoothSayApp/Resources/Info.plist` under `SUPublicEDKey`.
3. Add the **private** key to GitHub repository secrets as `SPARKLE_EDDSA_PRIVATE_KEY`.

### 2. Enable GitHub Pages

In **Settings → Pages**, set **Source** to **GitHub Actions**. Releases publish:

- `https://r1sox.github.io/SmoothSay/appcast.xml`
- `https://r1sox.github.io/SmoothSay/releases.json`

### 3. Optional Developer ID Signing & Notarization

By default, releases fall back to ad-hoc signing. To enable Developer ID signing and Apple notarization automatically, add these repository secrets:

- `APPLE_DEVELOPER_CERT_P12_BASE64`
- `APPLE_DEVELOPER_CERT_PASSWORD`
- `ASC_KEY_ID`
- `ASC_ISSUER_ID`
- `ASC_PRIVATE_KEY_P8`

### 4. Cutting a Release (`dev -> main -> v*`)

Release tags are only allowed on `main` (enforced by `.github/workflows/release.yml`). Never manually edit version numbers in `Info.plist` or `project.yml`.

1. On `dev`, add a `## [X.Y.Z]` (or `## [X.Y.Z-beta.N]`) entry in `CHANGELOG.md` and validate it:
   ```bash
   python3 scripts/release/extract_changelog.py --changelog CHANGELOG.md --validate-only
   ```
2. Merge `dev` into `main`.
3. Create and push an annotated tag on `main`:
   ```bash
   git checkout main && git pull
   git tag -a v0.1.0 -m "Release v0.1.0"
   git push origin v0.1.0
   ```
