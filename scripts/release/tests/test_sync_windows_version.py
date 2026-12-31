import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
SYNC_SCRIPT = REPO_ROOT / "scripts" / "release" / "sync_windows_version.py"
WINDOWS_DIR = REPO_ROOT / "windows"


class SyncWindowsVersionTests(unittest.TestCase):
    def test_syncs_all_four_windows_manifests(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dst = Path(tmp) / "windows"
            (dst / "src-tauri").mkdir(parents=True)
            (dst / "crates" / "smoothsay-core").mkdir(parents=True)

            shutil.copy2(WINDOWS_DIR / "package.json", dst / "package.json")
            shutil.copy2(WINDOWS_DIR / "src-tauri" / "tauri.conf.json", dst / "src-tauri" / "tauri.conf.json")
            shutil.copy2(WINDOWS_DIR / "src-tauri" / "Cargo.toml", dst / "src-tauri" / "Cargo.toml")
            shutil.copy2(
                WINDOWS_DIR / "crates" / "smoothsay-core" / "Cargo.toml",
                dst / "crates" / "smoothsay-core" / "Cargo.toml",
            )

            proc = subprocess.run(
                [sys.executable, str(SYNC_SCRIPT), "--windows-dir", str(dst), "--version", "v1.5.0"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(json.loads((dst / "package.json").read_text())["version"], "1.5.0")
            self.assertEqual(json.loads((dst / "src-tauri" / "tauri.conf.json").read_text())["version"], "1.5.0")
            self.assertIn('version = "1.5.0"', (dst / "src-tauri" / "Cargo.toml").read_text())
            self.assertIn('version = "1.5.0"', (dst / "crates" / "smoothsay-core" / "Cargo.toml").read_text())

            beta = subprocess.run(
                [sys.executable, str(SYNC_SCRIPT), "--windows-dir", str(dst), "--version", "v1.5.0-beta.2"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(beta.returncode, 0, beta.stderr)
            self.assertEqual(json.loads((dst / "src-tauri" / "tauri.conf.json").read_text())["version"], "1.5.0-2")


if __name__ == "__main__":
    unittest.main()
