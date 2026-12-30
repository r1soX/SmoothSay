import json
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
SCRIPTS_DIR = REPO_ROOT / "scripts" / "release"
EXTRACT_SCRIPT = SCRIPTS_DIR / "extract_changelog.py"
APPCAST_SCRIPT = SCRIPTS_DIR / "update_appcast.py"
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"

SAMPLE_CHANGELOG = """\
# Changelog

All notable changes to SmoothSay will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

### Fixed

## [0.2.0-beta.1] - 2026-12-29

### Added
- Sparkle 2 beta channel updates
- Guided TCC Recovery Banner after updates

### Security
- Escape <script>alert("xss")</script> & AT&T cleanly

## [0.1.0] - 2026-12-20

### Added
- Initial Apple Silicon local dictation release

[Unreleased]: https://github.com/r1soX/SmoothSay/compare/v0.2.0-beta.1...HEAD
[0.2.0-beta.1]: https://github.com/r1soX/SmoothSay/releases/tag/v0.2.0-beta.1
[0.1.0]: https://github.com/r1soX/SmoothSay/releases/tag/v0.1.0
"""


def run_script(script: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(script), *args],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
        check=False,
    )


class ExtractChangelogTests(unittest.TestCase):
    def test_validate_only_accepts_repo_changelog(self) -> None:
        result = run_script(
            EXTRACT_SCRIPT,
            "--changelog",
            str(REPO_ROOT / "CHANGELOG.md"),
            "--validate-only",
        )
        self.assertEqual(result.returncode, 0, msg=result.stderr)

    def test_validate_only_accepts_sample_keep_a_changelog(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            changelog = Path(tmpdir) / "CHANGELOG.md"
            changelog.write_text(SAMPLE_CHANGELOG, encoding="utf-8")

            result = run_script(
                EXTRACT_SCRIPT,
                "--changelog",
                str(changelog),
                "--validate-only",
            )
            self.assertEqual(result.returncode, 0, msg=result.stderr)

    def test_validate_only_rejects_malformed_or_empty_release_sections(self) -> None:
        invalid_cases = [
            # Missing [Unreleased]
            """# Changelog

## [0.1.0] - 2026-12-20

### Added
- Initial release
""",
            # Empty released version section
            """# Changelog

## [Unreleased]

## [0.1.0] - 2026-12-20

### Added
""",
            # Duplicate released version
            """# Changelog

## [Unreleased]

## [0.1.0] - 2026-12-20

### Added
- First

## [0.1.0] - 2026-12-21

### Fixed
- Second
""",
            # Heading missing brackets
            """# Changelog

## [Unreleased]

## 0.1.0 - 2026-12-20

### Added
- Missing brackets
""",
        ]

        with tempfile.TemporaryDirectory() as tmpdir:
            for index, content in enumerate(invalid_cases):
                changelog = Path(tmpdir) / f"CHANGELOG-{index}.md"
                changelog.write_text(content, encoding="utf-8")
                result = run_script(
                    EXTRACT_SCRIPT,
                    "--changelog",
                    str(changelog),
                    "--validate-only",
                )
                self.assertNotEqual(
                    result.returncode,
                    0,
                    msg=f"Case {index} unexpectedly passed validation",
                )

    def test_extracts_stable_and_beta_versions_and_releases_json_schema(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            changelog = tmp / "CHANGELOG.md"
            changelog.write_text(SAMPLE_CHANGELOG, encoding="utf-8")

            # Extract stable 0.1.0
            md_stable = tmp / "stable.md"
            html_stable = tmp / "stable.html"
            json_stable = tmp / "releases.json"
            res_stable = run_script(
                EXTRACT_SCRIPT,
                "--changelog",
                str(changelog),
                "--version",
                "0.1.0",
                "--release-notes-out",
                str(md_stable),
                "--html-out",
                str(html_stable),
                "--releases-json-out",
                str(json_stable),
            )
            self.assertEqual(res_stable.returncode, 0, msg=res_stable.stderr)

            stable_md_text = md_stable.read_text(encoding="utf-8")
            self.assertIn("### Added", stable_md_text)
            self.assertIn("Initial Apple Silicon local dictation release", stable_md_text)
            self.assertNotIn("Sparkle 2 beta channel updates", stable_md_text)

            # Extract beta 0.2.0-beta.1 (also test leading 'v' normalization)
            md_beta = tmp / "beta.md"
            html_beta = tmp / "beta.html"
            json_beta = tmp / "releases-beta.json"
            res_beta = run_script(
                EXTRACT_SCRIPT,
                "--changelog",
                str(changelog),
                "--version",
                "v0.2.0-beta.1",
                "--release-notes-out",
                str(md_beta),
                "--html-out",
                str(html_beta),
                "--releases-json-out",
                str(json_beta),
            )
            self.assertEqual(res_beta.returncode, 0, msg=res_beta.stderr)

            beta_md_text = md_beta.read_text(encoding="utf-8")
            self.assertIn("Sparkle 2 beta channel updates", beta_md_text)
            self.assertIn("Guided TCC Recovery Banner after updates", beta_md_text)
            self.assertNotIn("Initial Apple Silicon local dictation release", beta_md_text)

            # Check HTML escaping of <script> and &
            beta_html_text = html_beta.read_text(encoding="utf-8")
            self.assertNotIn("<script>", beta_html_text)
            self.assertIn("&lt;script&gt;alert(&quot;xss&quot;)&lt;/script&gt;", beta_html_text)
            self.assertIn("&amp; AT&amp;T", beta_html_text)
            self.assertIn("<h3>Added</h3>", beta_html_text)
            self.assertIn("<li>Sparkle 2 beta channel updates</li>", beta_html_text)

            # Check releases.json schema matching SmoothSayCore.ReleaseNote
            payload = json.loads(json_beta.read_text(encoding="utf-8"))
            self.assertEqual(list(payload.keys()), ["releases"])
            releases = payload["releases"]
            self.assertEqual(len(releases), 2)

            beta_entry = releases[0]
            self.assertEqual(beta_entry["id"], "0.2.0-beta.1")
            self.assertEqual(beta_entry["version"], "0.2.0-beta.1")
            self.assertEqual(beta_entry["date"], "2026-12-29")
            self.assertEqual(beta_entry["channel"], "beta")
            self.assertEqual(
                beta_entry["downloadURL"],
                "https://github.com/r1soX/SmoothSay/releases/download/"
                "v0.2.0-beta.1/SmoothSay-0.2.0-beta.1-arm64.zip",
            )
            self.assertEqual(beta_entry["sections"][0]["title"], "Added")
            self.assertEqual(
                beta_entry["sections"][0]["items"],
                [
                    "Sparkle 2 beta channel updates",
                    "Guided TCC Recovery Banner after updates",
                ],
            )

            stable_entry = releases[1]
            self.assertEqual(stable_entry["id"], "0.1.0")
            self.assertEqual(stable_entry["version"], "0.1.0")
            self.assertEqual(stable_entry["date"], "2026-12-20")
            self.assertEqual(stable_entry["channel"], "stable")
            self.assertEqual(
                stable_entry["downloadURL"],
                "https://github.com/r1soX/SmoothSay/releases/download/"
                "v0.1.0/SmoothSay-0.1.0-arm64.zip",
            )

    def test_extract_fails_fast_when_version_missing_or_empty(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            changelog = tmp / "CHANGELOG.md"
            changelog.write_text(
                """# Changelog

## [Unreleased]

## [0.2.0] - 2026-12-30

### Added
""",
                encoding="utf-8",
            )

            for missing_ver in ("0.9.9", "0.2.0"):
                result = run_script(
                    EXTRACT_SCRIPT,
                    "--changelog",
                    str(changelog),
                    "--version",
                    missing_ver,
                    "--release-notes-out",
                    str(tmp / "out.md"),
                    "--html-out",
                    str(tmp / "out.html"),
                    "--releases-json-out",
                    str(tmp / "out.json"),
                )
                self.assertNotEqual(
                    result.returncode,
                    0,
                    msg=f"Expected failure for version {missing_ver}",
                )


class UpdateAppcastTests(unittest.TestCase):
    def test_creates_fresh_appcast_and_merges_stable_and_beta_channels(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            appcast = tmp / "appcast.xml"

            notes_stable = tmp / "stable.html"
            notes_stable.write_text("<h3>Added</h3><ul><li>Initial release</li></ul>", encoding="utf-8")

            res1 = run_script(
                APPCAST_SCRIPT,
                "--appcast",
                str(appcast),
                "--version",
                "0.1.0",
                "--build",
                "202612201200",
                "--channel",
                "stable",
                "--zip-url",
                "https://github.com/r1soX/SmoothSay/releases/download/v0.1.0/SmoothSay-0.1.0-arm64.zip",
                "--ed-signature",
                "SIG_STABLE_1",
                "--length",
                "1024000",
                "--notes-html-file",
                str(notes_stable),
                "--min-system-version",
                "14.0",
                "--pub-date",
                "Sun, 20 Dec 2026 12:00:00 +0000",
            )
            self.assertEqual(res1.returncode, 0, msg=res1.stderr)

            raw_xml_1 = appcast.read_text(encoding="utf-8")
            self.assertIn("<![CDATA[<h3>Added</h3><ul><li>Initial release</li></ul>]]>", raw_xml_1)
            self.assertNotIn("&lt;![CDATA[", raw_xml_1)

            root_1 = ET.fromstring(raw_xml_1)
            items_1 = root_1.findall("./channel/item")
            self.assertEqual(len(items_1), 1)
            self.assertIsNone(items_1[0].find(f"{{{SPARKLE_NS}}}channel"))
            self.assertEqual(
                items_1[0].findtext(f"{{{SPARKLE_NS}}}shortVersionString"),
                "0.1.0",
            )
            self.assertEqual(
                items_1[0].findtext(f"{{{SPARKLE_NS}}}version"),
                "202612201200",
            )
            enclosure_1 = items_1[0].find("enclosure")
            self.assertIsNotNone(enclosure_1)
            self.assertEqual(enclosure_1.attrib[f"{{{SPARKLE_NS}}}edSignature"], "SIG_STABLE_1")
            self.assertEqual(enclosure_1.attrib["length"], "1024000")

            # Merge a beta item into existing appcast.xml
            notes_beta = tmp / "beta.html"
            notes_beta.write_text("<h3>Added</h3><ul><li>Beta channel</li></ul>", encoding="utf-8")

            res2 = run_script(
                APPCAST_SCRIPT,
                "--appcast",
                str(appcast),
                "--version",
                "0.2.0-beta.1",
                "--build",
                "202612291500",
                "--channel",
                "beta",
                "--zip-url",
                "https://github.com/r1soX/SmoothSay/releases/download/v0.2.0-beta.1/SmoothSay-0.2.0-beta.1-arm64.zip",
                "--ed-signature",
                "SIG_BETA_1",
                "--length",
                "2048000",
                "--notes-html-file",
                str(notes_beta),
                "--pub-date",
                "Tue, 29 Dec 2026 15:00:00 +0000",
            )
            self.assertEqual(res2.returncode, 0, msg=res2.stderr)

            raw_xml_2 = appcast.read_text(encoding="utf-8")
            # Both prior and new CDATA blocks must remain unescaped
            self.assertIn("<![CDATA[<h3>Added</h3><ul><li>Initial release</li></ul>]]>", raw_xml_2)
            self.assertIn("<![CDATA[<h3>Added</h3><ul><li>Beta channel</li></ul>]]>", raw_xml_2)
            self.assertNotIn("&lt;![CDATA[", raw_xml_2)

            root_2 = ET.fromstring(raw_xml_2)
            items_2 = root_2.findall("./channel/item")
            self.assertEqual(len(items_2), 2)

            by_version = {
                item.findtext(f"{{{SPARKLE_NS}}}shortVersionString"): item
                for item in items_2
            }
            self.assertIn("0.1.0", by_version)
            self.assertIn("0.2.0-beta.1", by_version)

            # Channel tag present ONLY on beta item
            self.assertIsNone(by_version["0.1.0"].find(f"{{{SPARKLE_NS}}}channel"))
            self.assertEqual(
                by_version["0.2.0-beta.1"].findtext(f"{{{SPARKLE_NS}}}channel"),
                "beta",
            )

            # Replace existing shortVersionString (0.2.0-beta.1) without duplicating
            res3 = run_script(
                APPCAST_SCRIPT,
                "--appcast",
                str(appcast),
                "--version",
                "0.2.0-beta.1",
                "--build",
                "202612291600",
                "--channel",
                "beta",
                "--zip-url",
                "https://github.com/r1soX/SmoothSay/releases/download/v0.2.0-beta.1/SmoothSay-0.2.0-beta.1-arm64.zip",
                "--ed-signature",
                "SIG_BETA_2",
                "--length",
                "2048999",
                "--notes-html-file",
                str(notes_beta),
                "--pub-date",
                "Tue, 29 Dec 2026 16:00:00 +0000",
            )
            self.assertEqual(res3.returncode, 0, msg=res3.stderr)

            root_3 = ET.fromstring(appcast.read_text(encoding="utf-8"))
            items_3 = root_3.findall("./channel/item")
            self.assertEqual(len(items_3), 2)
            by_version_3 = {
                item.findtext(f"{{{SPARKLE_NS}}}shortVersionString"): item
                for item in items_3
            }
            self.assertEqual(
                by_version_3["0.2.0-beta.1"].findtext(f"{{{SPARKLE_NS}}}version"),
                "202612291600",
            )
            self.assertEqual(
                by_version_3["0.2.0-beta.1"].find("enclosure").attrib[f"{{{SPARKLE_NS}}}edSignature"],
                "SIG_BETA_2",
            )
            self.assertEqual(
                by_version_3["0.2.0-beta.1"].find("enclosure").attrib["length"],
                "2048999",
            )

    def test_handles_cdata_closing_sequence_inside_notes(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            appcast = tmp / "appcast.xml"
            notes = tmp / "notes.html"
            notes.write_text("<p>Edge ]]> case</p>", encoding="utf-8")

            res = run_script(
                APPCAST_SCRIPT,
                "--appcast",
                str(appcast),
                "--version",
                "0.3.0",
                "--build",
                "202612300900",
                "--channel",
                "stable",
                "--zip-url",
                "https://github.com/r1soX/SmoothSay/releases/download/v0.3.0/SmoothSay-0.3.0-arm64.zip",
                "--ed-signature",
                "SIG_3",
                "--length",
                "512000",
                "--notes-html-file",
                str(notes),
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)

            raw_xml = appcast.read_text(encoding="utf-8")
            self.assertIn("]]]]><![CDATA[>", raw_xml)
            root = ET.fromstring(raw_xml)
            desc = root.findtext("./channel/item/description")
            self.assertEqual(desc, "<p>Edge ]]> case</p>")


if __name__ == "__main__":
    unittest.main()
