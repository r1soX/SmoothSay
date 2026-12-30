#!/usr/bin/env python3
"""Create or update a Sparkle 2 appcast.xml feed while preserving CDATA and prior items."""

from __future__ import annotations

import argparse
import email.utils
import re
import sys
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
FEED_URL = "https://r1sox.github.io/SmoothSay/appcast.xml"
CDATA_RE = re.compile(r"<!\[CDATA\[(.*?)\]\]>", re.DOTALL)

ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)


class AppcastError(ValueError):
    """Raised when appcast inputs or XML fail validation."""


def strip_leading_version_prefix(version: str) -> str:
    """Strip a leading 'v' or 'V' when immediately followed by a digit."""
    trimmed = version.strip()
    if len(trimmed) > 1 and trimmed[0] in ("v", "V") and trimmed[1].isdigit():
        return trimmed[1:]
    return trimmed


def wrap_cdata(content: str) -> str:
    """Wrap content in XML CDATA, safely splitting any literal ']]>' sequences."""
    safe_content = content.replace("]]>", "]]]]><![CDATA[>")
    return f"<![CDATA[{safe_content}]]>"


def _allocate_token(existing_text: str, token_map: dict[str, str], index: int) -> str:
    while True:
        candidate = f"__SMOOTHSAY_CDATA_{index}__"
        if candidate not in existing_text and candidate not in token_map:
            return candidate
        index += 1


def _extract_cdata_blocks(raw_xml: str) -> tuple[str, dict[str, str]]:
    token_map: dict[str, str] = {}
    parts: list[str] = []
    last_end = 0

    for idx, match in enumerate(CDATA_RE.finditer(raw_xml)):
        parts.append(raw_xml[last_end : match.start()])
        token = _allocate_token(raw_xml, token_map, idx)
        token_map[token] = match.group(0)
        parts.append(token)
        last_end = match.end()

    parts.append(raw_xml[last_end:])
    return ("".join(parts), token_map)


def _create_empty_appcast() -> ET.Element:
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "SmoothSay"
    ET.SubElement(channel, "link").text = FEED_URL
    ET.SubElement(channel, "description").text = (
        "Most recent changes with links to updates for SmoothSay."
    )
    ET.SubElement(channel, "language").text = "en"
    return rss


def _load_or_init_appcast(appcast_path: Path) -> tuple[ET.Element, dict[str, str], str]:
    if not appcast_path.exists():
        return (_create_empty_appcast(), {}, "")

    raw_xml = appcast_path.read_text(encoding="utf-8")
    if not raw_xml.strip():
        return (_create_empty_appcast(), {}, "")

    try:
        ET.fromstring(raw_xml)
    except ET.ParseError as exc:
        raise AppcastError(f"Existing appcast.xml is not well-formed XML: {exc}") from exc

    tokenized_xml, token_map = _extract_cdata_blocks(raw_xml)
    root = ET.fromstring(tokenized_xml)
    if root.find("channel") is None:
        raise AppcastError("Existing appcast.xml is missing required <channel> element.")
    return (root, token_map, raw_xml)


def _build_item(
    *,
    version: str,
    build: str,
    channel_name: str,
    zip_url: str,
    ed_signature: str,
    length: str,
    min_system_version: str,
    pub_date: str,
    notes_token: str,
) -> ET.Element:
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {version}"
    ET.SubElement(item, "pubDate").text = pub_date
    ET.SubElement(item, f"{{{SPARKLE_NS}}}version").text = build
    ET.SubElement(item, f"{{{SPARKLE_NS}}}shortVersionString").text = version
    ET.SubElement(item, f"{{{SPARKLE_NS}}}minimumSystemVersion").text = min_system_version

    # Sparkle 2 convention: omit <sparkle:channel> for stable, include for beta.
    if channel_name == "beta":
        ET.SubElement(item, f"{{{SPARKLE_NS}}}channel").text = "beta"

    ET.SubElement(item, "description").text = notes_token
    ET.SubElement(
        item,
        "enclosure",
        {
            "url": zip_url,
            f"{{{SPARKLE_NS}}}edSignature": ed_signature,
            "length": length,
            "type": "application/octet-stream",
        },
    )
    return item


def update_appcast(
    *,
    appcast_path: Path,
    version: str,
    build: str,
    channel_name: str,
    zip_url: str,
    ed_signature: str,
    length: str,
    notes_html: str,
    min_system_version: str,
    pub_date: str,
) -> str:
    normalized_version = strip_leading_version_prefix(version)
    if not normalized_version:
        raise AppcastError("Version cannot be empty.")
    if not build.strip():
        raise AppcastError("Build number cannot be empty.")
    if not zip_url.strip():
        raise AppcastError("ZIP URL cannot be empty.")
    if not ed_signature.strip():
        raise AppcastError("Sparkle EdDSA signature cannot be empty.")

    try:
        parsed_length = int(length)
    except ValueError as exc:
        raise AppcastError(f"Enclosure length must be an integer, got '{length}'.") from exc
    if parsed_length <= 0:
        raise AppcastError(f"Enclosure length must be positive, got '{length}'.")

    root, token_map, raw_xml = _load_or_init_appcast(appcast_path)
    channel_el = root.find("channel")
    if channel_el is None:
        raise AppcastError("Missing <channel> element in appcast XML.")

    notes_token = _allocate_token(raw_xml + notes_html, token_map, len(token_map))
    token_map[notes_token] = wrap_cdata(notes_html)

    new_item = _build_item(
        version=normalized_version,
        build=build.strip(),
        channel_name=channel_name,
        zip_url=zip_url.strip(),
        ed_signature=ed_signature.strip(),
        length=str(parsed_length),
        min_system_version=min_system_version.strip(),
        pub_date=pub_date.strip(),
        notes_token=notes_token,
    )

    metadata_children: list[ET.Element] = []
    preserved_items: list[ET.Element] = []
    short_ver_tag = f"{{{SPARKLE_NS}}}shortVersionString"

    for child in list(channel_el):
        if child.tag != "item":
            metadata_children.append(child)
            continue

        existing_ver = strip_leading_version_prefix(child.findtext(short_ver_tag) or "")
        if existing_ver == normalized_version:
            continue
        preserved_items.append(child)

    channel_el[:] = [*metadata_children, new_item, *preserved_items]

    ET.indent(root, space="  ")
    serialized = '<?xml version="1.0" encoding="utf-8"?>\n' + ET.tostring(
        root, encoding="unicode"
    )
    if not serialized.endswith("\n"):
        serialized += "\n"

    for token, cdata_literal in token_map.items():
        serialized = serialized.replace(token, cdata_literal)

    try:
        ET.fromstring(serialized)
    except ET.ParseError as exc:
        raise AppcastError(f"Generated appcast.xml failed XML validation: {exc}") from exc

    appcast_path.parent.mkdir(parents=True, exist_ok=True)
    appcast_path.write_text(serialized, encoding="utf-8")
    return serialized


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Create or update Sparkle 2 appcast.xml with release metadata."
    )
    parser.add_argument("--appcast", required=True, help="Path to appcast.xml")
    parser.add_argument("--version", required=True, help="Short marketing version (e.g. 0.1.0)")
    parser.add_argument("--build", required=True, help="Numeric Sparkle build version")
    parser.add_argument(
        "--channel",
        required=True,
        choices=["stable", "beta"],
        help="Release channel ('stable' or 'beta')",
    )
    parser.add_argument("--zip-url", required=True, help="HTTPS URL to release .zip archive")
    parser.add_argument("--ed-signature", required=True, help="Sparkle EdDSA signature")
    parser.add_argument("--length", required=True, help="Archive size in bytes")
    parser.add_argument(
        "--notes-html-file",
        required=True,
        help="Path to sanitized HTML release notes file",
    )
    parser.add_argument(
        "--min-system-version",
        default="14.0",
        help="Minimum macOS version (default: 14.0)",
    )
    parser.add_argument(
        "--pub-date",
        help="RFC 2822 publication timestamp (default: current UTC time)",
    )
    return parser


def main(argv: Optional[list[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)

    notes_path = Path(args.notes_html_file)
    if not notes_path.is_file():
        print(f"Error: Notes HTML file not found: {notes_path}", file=sys.stderr)
        return 1

    pub_date = args.pub_date or email.utils.format_datetime(
        datetime.now(timezone.utc), usegmt=True
    )

    try:
        notes_html = notes_path.read_text(encoding="utf-8").strip()
        update_appcast(
            appcast_path=Path(args.appcast),
            version=args.version,
            build=args.build,
            channel_name=args.channel,
            zip_url=args.zip_url,
            ed_signature=args.ed_signature,
            length=args.length,
            notes_html=notes_html,
            min_system_version=args.min_system_version,
            pub_date=pub_date,
        )
    except (OSError, UnicodeDecodeError, AppcastError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
