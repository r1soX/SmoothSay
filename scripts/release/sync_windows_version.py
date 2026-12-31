#!/usr/bin/env python3
"""Synchronize SmoothSay Windows Pure-Rust manifests from the Git release tag.

Per AGENTS.md, the Git tag (`vMAJOR.MINOR.PATCH`) is the single source of truth
for release versions; this script updates the Windows Cargo manifests in CI
right before compiling and packaging the NSIS `.exe` installer.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

SEMVER_RE = re.compile(r"^v?(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)$")
CARGO_VERSION_RE = re.compile(r'^(version\s*=\s*")([^"]+)(")', re.MULTILINE)


def normalize_version(raw: str) -> str:
    match = SEMVER_RE.match(raw.strip())
    if not match:
        raise ValueError(f"Invalid version tag: {raw!r} (expected vMAJOR.MINOR.PATCH)")
    return match.group(1)


def update_cargo_toml(path: Path, version: str) -> None:
    text = path.read_text(encoding="utf-8")
    updated, count = CARGO_VERSION_RE.subn(rf"\g<1>{version}\g<3>", text, count=1)
    if count != 1:
        raise ValueError(f"Could not locate package version in {path}")
    path.write_text(updated, encoding="utf-8")


def sync_windows_manifests(windows_root: Path, version_tag: str) -> str:
    version = normalize_version(version_tag)
    update_cargo_toml(windows_root / "app" / "Cargo.toml", version)
    update_cargo_toml(windows_root / "crates" / "smoothsay-core" / "Cargo.toml", version)
    return version


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Sync Windows manifests to a release tag version.")
    parser.add_argument("--version", required=True, help="Release tag or SemVer (e.g. v1.5.0)")
    parser.add_argument(
        "--windows-root",
        default="windows",
        help="Path to the windows/ directory (default: windows)",
    )
    args = parser.parse_args(argv)
    version = sync_windows_manifests(Path(args.windows_root), args.version)
    print(f"Synced Windows manifests to {version}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
