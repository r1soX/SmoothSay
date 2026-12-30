# Contributing to SmoothSay

Thank you for your interest in contributing to SmoothSay! Whether it's a bug report, a new feature, a translation, or a documentation fix, every contribution is welcome.

## Requirements

- Mac with Apple Silicon (`arm64`)
- macOS 14.0 (Sonoma) or newer
- Xcode 16+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [SwiftLint](https://github.com/realm/SwiftLint):

```bash
brew install xcodegen swiftlint
```

## Getting Started

1. Fork the repository and clone your fork.
2. Create a feature branch from `dev`:

```bash
git checkout dev
git pull origin dev
git checkout -b feat/your-feature-name
```

3. Generate the Xcode project and run checks:

```bash
xcodegen generate
swiftlint lint --strict
swift test
```

4. Open `SmoothSay.xcodeproj` in Xcode to build and run the app locally.

## Branching & Commit Guidelines

- **Always target `dev`** in pull requests. `main` is reserved for verified releases only.
- **Do not manually edit version numbers** in `Info.plist` or `project.yml` — release versions are managed exclusively via Git tags (`vMAJOR.MINOR.PATCH`) and GitHub Actions.
- **Keep commits clean and readable** — short, clear messages explaining *what* changed (for example: `Add meeting recorder and watch folder`, `Fix HUD capsule layout after dictation`).
- **Update changelogs** — if your change is user-facing, add a short, plain-language entry under `[Unreleased]` in both `CHANGELOG.md` (Russian) and `CHANGELOG.en.md` (English).

## Questions or Ideas?

If you're unsure about a design decision or want to discuss an idea before writing code, start a thread in [GitHub Discussions](https://github.com/r1soX/SmoothSay/discussions).
