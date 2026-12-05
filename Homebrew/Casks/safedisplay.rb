cask "safedisplay" do
  version "1.0.0"
  sha256 "de38a491803d214697b6c6a09e3af7074c5c0c17f5fcb4d1a0aa60fafa94ff5b"

  url "https://github.com/zmk5566/SafeDisplay/releases/download/v#{version}/SafeDisplay-v#{version}-arm64.zip"
  name "SafeDisplay"
  desc "macOS display output controller, EDID override, and HDMI link diagnostics"
  homepage "https://github.com/zmk5566/SafeDisplay"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "SafeDisplay.app"
  binary "#{appdir}/SafeDisplay.app/Contents/Resources/bin/safedisplay"

  zap trash: [
    "~/Library/Application Support/SafeDisplay",
    "~/Library/Preferences/dev.safedisplay.app.plist",
  ]
end
