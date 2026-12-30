cask "smoothsay" do
  version "1.2.0"
  sha256 "4e6a51de4f46a40ee42fc04df5d9ad6793d98d260cecf2f2d5500209013e5925"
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
