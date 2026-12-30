cask "smoothsay" do
  version "1.0.1"
  sha256 "1744b4661a029cfff7bf0ff5d218c7f3e40dde6df90cde1d37bd0baf433ea0f4"

  url "https://github.com/r1soX/SmoothSay/releases/download/v#{version}/SmoothSay-#{version}-arm64.dmg",
      verified: "github.com/r1soX/SmoothSay/"
  name "SmoothSay"
  desc "100% offline voice dictation, meeting recorder, and local AI editor for macOS"
  homepage "https://r1sox.github.io/SmoothSay/"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: ">= :sonoma"

  app "SmoothSay.app"

  zap trash: [
    "~/Library/Application Support/SmoothSay",
    "~/Library/Caches/SmoothSay",
    "~/Library/Preferences/com.smoothsay.app.plist",
  ]

  caveats <<~EOS
    SmoothSay is an open-source ad-hoc signed build (without Apple Developer ID notarization).
    If macOS Gatekeeper blocks the first launch, run:
      xattr -cr /Applications/SmoothSay.app
  EOS
end
