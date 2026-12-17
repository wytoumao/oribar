cask "oribar" do
  version "1.0.2"
  sha256 "73b46eb13369f716e270b98a75f1925ebcad1b53e8976366dcb8668bf0ad5cac"

  url "https://github.com/wytoumao/oribar/releases/download/v#{version}/Oribar-#{version}.dmg"
  name "Oribar"
  desc "Origami-swift native macOS launcher, local encrypted vault, clipboard manager, screenshot OCR studio, and developer utilities"
  homepage "https://github.com/wytoumao/oribar"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates false
  depends_on macos: ">= :sonoma"

  app "Oribar.app"

  zap trash: [
    "~/Library/Application Support/Oribar",
    "~/Library/Caches/io.oribar.app",
    "~/Library/Preferences/io.oribar.app.plist",
    "~/Library/Saved Application State/io.oribar.app.savedState",
  ]
end
