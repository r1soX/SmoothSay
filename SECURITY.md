# Security Policy

## Privacy Architecture

SmoothSay is designed to run **100% locally on Apple Silicon**:
- Voice dictation, meeting recording, and audio/video file transcription run on-device via `whisper.cpp` (Metal).
- Text cleanup, summaries, and Q&A run on-device via a local `llama.cpp` server bound strictly to `127.0.0.1`.
- SmoothSay does not include analytics, telemetry, or third-party cloud APIs for your voice or text.
- App updates are delivered over HTTPS via Sparkle 2 and verified with an EdDSA signature before installation.

## Supported Versions

Security fixes are provided for the latest stable release on `main`.

| Version | Supported |
| ------- | --------- |
| Latest (`1.x`) | Yes |
| Pre-releases (`0.1.0-beta.*`) | No |

## Reporting a Vulnerability

If you discover a security vulnerability, **please do not open a public GitHub issue**.

Instead, report it privately using [GitHub Private Vulnerability Reporting](https://github.com/r1soX/SmoothSay/security/advisories/new).

Please include:
- A clear description of the vulnerability and its potential impact.
- Steps to reproduce or a proof of concept.
- Your macOS and SmoothSay version.

We will acknowledge your report as quickly as possible and coordinate a fix before public disclosure.
