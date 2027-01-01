# brew tap flisk-sh/browser https://github.com/flisk-sh/browser
# brew trust flisk-sh/browser
# brew install --cask flisk-browser
cask "flisk-browser" do
  version :latest
  sha256 :no_check

  url "https://github.com/flisk-sh/browser/releases/latest/download/Flisk-Browser-macOS.dmg"
  name "Flisk Browser"
  desc "Flisk Browser for the Mac"
  homepage "https://github.com/flisk-sh/browser"

  app "Flisk Browser.app"

  # We pay Apple no signing fee: without this the Mac stops the app at its first opening.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/Flisk Browser.app"], sudo: false
  end
end
