import tempfile
import unittest
from pathlib import Path

from scripts.release.sync_windows_version import normalize_version, sync_windows_manifests


class SyncWindowsVersionTests(unittest.TestCase):
    def test_normalize_strips_v_prefix(self) -> None:
        self.assertEqual(normalize_version("v1.5.0"), "1.5.0")
        self.assertEqual(normalize_version("1.5.2-rc.1"), "1.5.2-rc.1")

    def test_normalize_rejects_invalid_version(self) -> None:
        with self.assertRaises(ValueError):
            normalize_version("not-a-version")

    def test_sync_updates_pure_rust_cargo_manifests(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "app").mkdir(parents=True)
            (root / "crates" / "smoothsay-core").mkdir(parents=True)

            (root / "app" / "Cargo.toml").write_text(
                '[package]\nname = "smoothsay"\nversion = "0.0.0"\n',
                encoding="utf-8",
            )
            (root / "crates" / "smoothsay-core" / "Cargo.toml").write_text(
                '[package]\nname = "smoothsay-core"\nversion = "0.0.0"\n',
                encoding="utf-8",
            )

            synced = sync_windows_manifests(root, "v1.5.0")
            self.assertEqual(synced, "1.5.0")
            self.assertIn('version = "1.5.0"', (root / "app" / "Cargo.toml").read_text(encoding="utf-8"))
            self.assertIn(
                'version = "1.5.0"',
                (root / "crates" / "smoothsay-core" / "Cargo.toml").read_text(encoding="utf-8"),
            )


if __name__ == "__main__":
    unittest.main()
