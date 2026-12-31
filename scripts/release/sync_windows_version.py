#!/usr/bin/env python3
"""Synchronize SmoothSay Windows manifests with the Git release tag version.

Single source of truth for versioning is the Git tag (vMAJOR.MINOR.PATCH[-beta.N]).
"""

from __future__ import annotations

import argparse
import json
import re
from pathlib import Path


def sync_json_version(path: Path, version: str) -> None:
    data = json.loads(path.read_text(encoding="utf-8"))
    data["version"] = version
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def sync_cargo_version(path: Path, version: str) -> None:
    content = path.read_text(encoding="utf-8")
    updated, count = re.subn(
        r'(?m)^version\s*=\s*"[^"]+"',
        f'version = "{version}"',
        content,
        count=1,
    )
    if count != 1:
        raise RuntimeError(f"Could not update package version in {path}")
    path.write_text(updated, encoding="utf-8")


def msi_compatible_version(version: str) -> str:
    """WiX MSI only allows numeric prerelease identifiers (<= 65535), e.g. 1.5.0-beta.2 -> 1.5.0-2."""
    match = re.match(r"^([0-9]+\.[0-9]+\.[0-9]+)-beta\.([0-9]+)$", version)
    if match:
        return f"{match.group(1)}-{match.group(2)}"
    return version


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--windows-dir", required=True, type=Path)
    parser.add_argument("--version", required=True)
    args = parser.parse_args()

    version = args.version.lstrip("v").strip()
    if not re.match(r"^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$", version):
        raise SystemExit(f"Invalid SemVer version: {version}")

    tauri_version = msi_compatible_version(version)
    root = args.windows_dir
    sync_json_version(root / "package.json", version)
    sync_json_version(root / "src-tauri" / "tauri.conf.json", tauri_version)
    sync_cargo_version(root / "src-tauri" / "Cargo.toml", version)
    sync_cargo_version(root / "crates" / "smoothsay-core" / "Cargo.toml", version)
    print(f"Synchronized Windows manifests to {version} (tauri/msi: {tauri_version})")


if __name__ == "__main__":
    main()
