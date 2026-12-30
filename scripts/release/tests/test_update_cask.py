import tempfile
import unittest
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from update_cask import update_cask_content  # noqa: E402


SAMPLE_CASK = """cask "smoothsay" do
  version "1.0.1"
  sha256 "1744b4661a029cfff7bf0ff5d218c7f3e40dde6df90cde1d37bd0baf433ea0f4"

  url "https://github.com/r1soX/SmoothSay/releases/download/v#{version}/SmoothSay-#{version}-arm64.dmg"
  app "SmoothSay.app"
end
"""


class UpdateCaskTests(unittest.TestCase):
    def test_updates_version_and_sha256_and_strips_leading_v(self) -> None:
        new_sha = "A" * 64
        updated = update_cask_content(SAMPLE_CASK, "v1.2.0", new_sha)
        self.assertIn('  version "1.2.0"', updated)
        self.assertIn(f'  sha256 "{"a" * 64}"', updated)

    def test_rejects_invalid_sha256(self) -> None:
        with self.assertRaises(ValueError):
            update_cask_content(SAMPLE_CASK, "1.2.0", "not-a-sha")

    def test_real_repo_cask_is_valid_target(self) -> None:
        cask_path = Path(__file__).resolve().parents[3] / "Casks" / "smoothsay.rb"
        content = cask_path.read_text(encoding="utf-8")
        updated = update_cask_content(content, "1.0.2", "0" * 64)
        self.assertIn('  version "1.0.2"', updated)
        self.assertIn(f'  sha256 "{"0" * 64}"', updated)


if __name__ == "__main__":
    unittest.main()
