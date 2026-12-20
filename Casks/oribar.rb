cask "oribar" do
  version "1.0.6"
  sha256 "f79991505c15934bee05f5c496b985b9b9a48fb8a2167bcb399ca10147aaf9d2"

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
