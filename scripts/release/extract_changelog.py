#!/usr/bin/env python3
"""Parse, validate, and extract release artifacts from Keep a Changelog Markdown."""

from __future__ import annotations

import argparse
import html
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Optional

DEFAULT_REPO = "r1soX/SmoothSay"

LINK_REF_RE = re.compile(r"^\[[^\]]+\]:\s*\S+")
BRACKETED_HEADING_RE = re.compile(r"^\[([^\]]+)\](.*)$")
SEMVER_RE = re.compile(
    r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$"
)


class ChangelogError(ValueError):
    """Raised when CHANGELOG.md fails structural or version validation."""


@dataclass(frozen=True)
class ChangelogSection:
    title: str
    items: list[str]


@dataclass(frozen=True)
class ReleaseEntry:
    version: str
    date: Optional[str]
    is_unreleased: bool
    sections: list[ChangelogSection]

    @property
    def has_items(self) -> bool:
        return any(bool(section.items) for section in self.sections)


def strip_leading_version_prefix(version: str) -> str:
    """Strip a leading 'v' or 'V' when immediately followed by a digit."""
    trimmed = version.strip()
    if len(trimmed) > 1 and trimmed[0] in ("v", "V") and trimmed[1].isdigit():
        return trimmed[1:]
    return trimmed


def channel_for_version(version: str) -> str:
    """Return 'beta' for prerelease versions and 'stable' otherwise."""
    normalized = strip_leading_version_prefix(version)
    core_and_prerelease = normalized.split("+", 1)[0]
    if "-" in core_and_prerelease:
        return "beta"
    return "stable"


def _extract_date(remainder: str) -> Optional[str]:
    cleaned = remainder.strip()
    for separator in ("-", "–", "—"):
        if cleaned.startswith(separator):
            cleaned = cleaned[len(separator) :].strip()
            break
    return cleaned or None


def _parse_release_heading(heading_body: str) -> tuple[str, Optional[str], bool]:
    match = BRACKETED_HEADING_RE.match(heading_body.strip())
    if not match:
        raise ChangelogError(
            f"Release heading must use Keep a Changelog '[version]' syntax: '## {heading_body}'"
        )

    raw_label = match.group(1).strip()
    remainder = match.group(2)
    if not raw_label:
        raise ChangelogError("Release heading '[...]' cannot be empty.")

    if raw_label.lower() == "unreleased":
        return ("Unreleased", None, True)

    version = strip_leading_version_prefix(raw_label)
    if not SEMVER_RE.match(version):
        raise ChangelogError(
            f"Release version '{raw_label}' is not valid semantic versioning (expected MAJOR.MINOR.PATCH[-prerelease])."
        )

    return (version, _extract_date(remainder), False)


def parse_and_validate_changelog(markdown: str) -> list[ReleaseEntry]:
    """Parse Keep a Changelog Markdown and validate structure and release entries."""
    lines = markdown.replace("\r\n", "\n").split("\n")

    entries: list[ReleaseEntry] = []
    seen_versions: set[str] = set()
    has_unreleased = False

    active_version: Optional[str] = None
    active_date: Optional[str] = None
    active_is_unreleased = False
    active_sections: list[ChangelogSection] = []
    current_section_title: Optional[str] = None
    current_items: list[str] = []

    def flush_section() -> None:
        nonlocal current_section_title, current_items
        if current_section_title is not None and current_items:
            active_sections.append(
                ChangelogSection(title=current_section_title, items=list(current_items))
            )
        current_section_title = None
        current_items = []

    def flush_release() -> None:
        nonlocal active_version, active_date, active_is_unreleased, active_sections
        if active_version is None:
            return
        flush_section()
        entry = ReleaseEntry(
            version=active_version,
            date=active_date,
            is_unreleased=active_is_unreleased,
            sections=list(active_sections),
        )
        if not entry.is_unreleased and not entry.has_items:
            raise ChangelogError(
                f"Release section '[{entry.version}]' has no changelog items."
            )
        entries.append(entry)
        active_version = None
        active_date = None
        active_is_unreleased = False
        active_sections = []

    for raw_line in lines:
        if LINK_REF_RE.match(raw_line.strip()):
            continue

        if raw_line.startswith("## "):
            flush_release()
            heading_body = raw_line[3:].strip()
            if not heading_body:
                raise ChangelogError("Empty '##' release heading found.")
            version, date, is_unreleased = _parse_release_heading(heading_body)
            if is_unreleased:
                if has_unreleased:
                    raise ChangelogError("Duplicate '[Unreleased]' section found.")
                has_unreleased = True
            else:
                if version in seen_versions:
                    raise ChangelogError(f"Duplicate release section '[{version}]' found.")
                seen_versions.add(version)

            active_version = version
            active_date = date
            active_is_unreleased = is_unreleased
            continue

        if active_version is None:
            continue

        if raw_line.startswith("### "):
            flush_section()
            section_title = raw_line[4:].strip()
            current_section_title = section_title or None
            continue

        trimmed = raw_line.strip()
        if not trimmed or trimmed.startswith("#"):
            continue

        if trimmed.startswith("- ") or trimmed.startswith("* "):
            bullet_text = trimmed[2:].strip()
            if current_section_title is None:
                current_section_title = "Changes"
            if bullet_text:
                current_items.append(bullet_text)
        elif current_items:
            current_items[-1] = f"{current_items[-1]} {trimmed}"

    flush_release()

    if not has_unreleased:
        raise ChangelogError("Changelog must contain a '## [Unreleased]' section.")

    return entries


def render_release_markdown(entry: ReleaseEntry) -> str:
    """Render GitHub Release Markdown for a single release entry."""
    blocks: list[str] = []
    for section in entry.sections:
        lines = [f"### {section.title}"]
        lines.extend(f"- {item}" for item in section.items)
        blocks.append("\n".join(lines))
    return "\n\n".join(blocks) + "\n"


def render_release_html(entry: ReleaseEntry) -> str:
    """Render HTML-escaped release notes suitable for Sparkle appcast CDATA."""
    blocks: list[str] = []
    for section in entry.sections:
        escaped_title = html.escape(section.title, quote=True)
        lines = [f"<h3>{escaped_title}</h3>", "<ul>"]
        for item in section.items:
            lines.append(f"  <li>{html.escape(item, quote=True)}</li>")
        lines.append("</ul>")
        blocks.append("\n".join(lines))
    return "\n".join(blocks) + "\n"


def build_releases_json_payload(entries: list[ReleaseEntry], repo: str) -> dict[str, Any]:
    """Build JSON payload matching SmoothSayCore.ChangelogParser.parseReleasesJSON."""
    releases: list[dict[str, Any]] = []
    for entry in entries:
        if entry.is_unreleased:
            continue
        release_obj: dict[str, Any] = {
            "id": entry.version,
            "version": entry.version,
            "channel": channel_for_version(entry.version),
            "sections": [
                {"title": section.title, "items": list(section.items)}
                for section in entry.sections
            ],
            "downloadURL": (
                f"https://github.com/{repo}/releases/download/"
                f"v{entry.version}/SmoothSay-{entry.version}-arm64.zip"
            ),
        }
        if entry.date is not None:
            release_obj["date"] = entry.date
        releases.append(release_obj)
    return {"releases": releases}


def _write_text(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Validate Keep a Changelog files and extract release notes, HTML, and releases.json."
    )
    parser.add_argument("--changelog", required=True, help="Path to CHANGELOG.md")
    parser.add_argument(
        "--validate-only",
        action="store_true",
        help="Validate Keep a Changelog structure and exit.",
    )
    parser.add_argument("--version", help="Target release version (e.g. 0.1.0 or v0.1.0)")
    parser.add_argument("--release-notes-out", help="Output path for GitHub Release Markdown")
    parser.add_argument("--html-out", help="Output path for sanitized HTML notes")
    parser.add_argument("--releases-json-out", help="Output path for releases.json")
    parser.add_argument(
        "--repo",
        default=DEFAULT_REPO,
        help=f"GitHub owner/repo for downloadURL generation (default: {DEFAULT_REPO})",
    )
    return parser


def main(argv: Optional[list[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)

    changelog_path = Path(args.changelog)
    if not changelog_path.is_file():
        print(f"Error: Changelog file not found: {changelog_path}", file=sys.stderr)
        return 1

    try:
        markdown = changelog_path.read_text(encoding="utf-8")
        entries = parse_and_validate_changelog(markdown)
    except (OSError, UnicodeDecodeError, ChangelogError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    if args.validate_only:
        return 0

    if not args.version:
        print("Error: --version is required unless --validate-only is specified.", file=sys.stderr)
        return 1

    target_version = strip_leading_version_prefix(args.version)
    matching = next(
        (entry for entry in entries if not entry.is_unreleased and entry.version == target_version),
        None,
    )
    if matching is None:
        print(
            f"Error: Version '{target_version}' not found in {changelog_path}.",
            file=sys.stderr,
        )
        return 1

    if not matching.has_items:
        print(
            f"Error: Version '{target_version}' has no changelog items.",
            file=sys.stderr,
        )
        return 1

    if args.release_notes_out:
        _write_text(Path(args.release_notes_out), render_release_markdown(matching))

    if args.html_out:
        _write_text(Path(args.html_out), render_release_html(matching))

    if args.releases_json_out:
        payload = build_releases_json_payload(entries, repo=args.repo)
        _write_text(
            Path(args.releases_json_out),
            json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
        )

    return 0


if __name__ == "__main__":
    sys.exit(main())
