#!/usr/bin/env python3
"""Update version and sha256 inside Casks/smoothsay.rb for a new release."""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

VERSION_RE = re.compile(r'^(\s*version\s+")[^"]+(")\s*$', re.MULTILINE)
SHA256_RE = re.compile(r'^(\s*sha256\s+")[0-9a-fA-F]{64}(")\s*$', re.MULTILINE)
SHA256_VALUE_RE = re.compile(r"^[0-9a-fA-F]{64}$")


def update_cask_content(content: str, version: str, sha256: str) -> str:
    clean_version = version.lstrip("v").strip()
    clean_sha = sha256.strip().lower()

    if not clean_version:
        raise ValueError("Version must not be empty.")
    if not SHA256_VALUE_RE.match(clean_sha):
        raise ValueError(f"Invalid SHA-256 hex digest: {sha256!r}")

    updated, v_count = VERSION_RE.subn(rf"\g<1>{clean_version}\g<2>", content, count=1)
    if v_count != 1:
        raise ValueError("Could not find version line in Cask file.")

    updated, s_count = SHA256_RE.subn(rf"\g<1>{clean_sha}\g<2>", updated, count=1)
    if s_count != 1:
        raise ValueError("Could not find sha256 line in Cask file.")

    return updated


def main() -> int:
    parser = argparse.ArgumentParser(description="Update Homebrew Cask version and sha256.")
    parser.add_argument("--cask", required=True, type=Path, help="Path to Casks/smoothsay.rb")
    parser.add_argument("--version", required=True, help="Release version (e.g. 1.0.2 or v1.0.2)")
    parser.add_argument("--sha256", required=True, help="64-character hex SHA-256 of the DMG")
    args = parser.parse_args()

    content = args.cask.read_text(encoding="utf-8")
    updated = update_cask_content(content, args.version, args.sha256)
    args.cask.write_text(updated, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
