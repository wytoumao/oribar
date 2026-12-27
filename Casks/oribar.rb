cask "oribar" do
  version "1.0.7"
  sha256 "945180097ff03b454ac8c56aee26900a29f4e288cd5f406179e05885ab54b499"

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
