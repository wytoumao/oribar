cask "oribar" do
  version "1.0.3"
  sha256 "1fde3a80dced102e66f6d6aff7bc6be27fb9f5e235c92c11784017fa7ac607f8"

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
