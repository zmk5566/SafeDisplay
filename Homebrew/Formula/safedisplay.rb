class Safedisplay < Formula
  desc "macOS display output controller, EDID override, and HDMI link diagnostics"
  homepage "https://github.com/zmk5566/SafeDisplay"
  url "https://github.com/zmk5566/SafeDisplay/archive/refs/tags/v1.0.0.tar.gz"
  sha256 "537fa088821f807df446107a512c253a2bfdb3057c9c3d981ef1e5edd5cca52f"
  license "MIT"

  depends_on :macos
  depends_on macos: :sonoma

  def install
    sdk = Utils.safe_popen_read("xcrun", "--show-sdk-path").strip
    arch = Hardware::CPU.arm? ? "arm64" : "x86_64"

    system "clang", "-c", "-fobjc-arc", "-O2", "-arch", arch,
           "-isysroot", sdk,
           "-mmacosx-version-min=14.0",
           "Sources/Core/DisplayBridge.m",
           "-o", "DisplayBridge.o"

    system "swiftc", "-O", "-target", "#{arch}-apple-macosx14.0",
           "-sdk", sdk,
           "-import-objc-header", "Sources/Core/DisplayBridge.h",
           "Sources/Core/Localization.swift",
           "Sources/Core/Models.swift",
           "Sources/CLI/main.swift",
           "DisplayBridge.o",
           "-framework", "Foundation",
           "-framework", "CoreGraphics",
           "-framework", "ColorSync",
           "-framework", "QuartzCore",
           "-framework", "IOKit",
           "-o", "safedisplay"

    bin.install "safedisplay"
    pkgshare.install "Resources/clean-1080p-8bit-hdmi14.edid"
  end

  service do
    run [opt_bin/"safedisplay", "watch", "--preset", "rgb8-full"]
    keep_alive true
    log_path var/"log/safedisplay.log"
    error_log_path var/"log/safedisplay.err.log"
  end

  test do
    assert_match "safedisplay", shell_output("#{bin}/safedisplay --version")
    assert_match "Logical:", shell_output("#{bin}/safedisplay status")
  end
end
