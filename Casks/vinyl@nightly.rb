cask "vinyl@nightly" do
  # The newest build, whatever it is, so a release needs no commit here. The price: Homebrew checks no checksum;
  # the download rests on HTTPS to the same repository this file comes from.
  version :latest
  sha256 :no_check

  url "https://github.com/cmxau/vinyl-for-mac/releases/download/nightly/Vinyl.dmg"
  name "Vinyl Nightly"
  desc "Turntable on your desktop that shows what is playing"
  homepage "https://github.com/cmxau/vinyl-for-mac"

  auto_updates false
  conflicts_with cask: "vinyl"
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Vinyl.app"

  uninstall quit: "local.vinyl"

  zap trash: [
    "~/Library/Application Support/Vinyl",
    "~/Library/Preferences/local.vinyl.plist",
  ]

  caveats <<~CAVEATS
    Vinyl is not notarized. The first time, macOS blocks it until you allow it in
    System Settings, Privacy & Security.
  CAVEATS
end
