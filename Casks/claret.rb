cask "claret" do
  version "0.10.0"
  sha256 "c75f78833e628f4155596411926924d50bfc48e3edd5f032947823e9962c6d7b"

  url "https://github.com/TylerJNewman/claret/releases/download/v#{version}/Claret-v#{version}-macos-arm64.zip"
  name "Claret"
  desc "Fast app launcher and Spotlight-free file search written in Blood"
  homepage "https://github.com/TylerJNewman/claret"

  depends_on arch: :arm64
  depends_on macos: ">= :sequoia"

  app "Claret.app"
  binary "#{appdir}/Claret.app/Contents/MacOS/claret"

  postflight do
    system_command "/usr/bin/xattr",
                   args:         ["-dr", "com.apple.quarantine", "#{appdir}/Claret.app"],
                   must_succeed: false
  end

  uninstall quit: "com.tylerjnewman.claret"

  zap trash: [
    "~/.config/claret",
    "~/.local/state/claret",
    "~/Library/LaunchAgents/com.tylerjnewman.claret.plist",
    "~/Library/Logs/claret.log",
    "~/Library/Logs/claret-stall.txt",
  ]

  caveats <<~EOS
    Claret is ad-hoc signed; this cask clears the quarantine attribute automatically.
    To use Cmd+Space, disable Show Spotlight search in System Settings > Keyboard > Keyboard Shortcuts > Spotlight.
    Press Cmd+, in Claret (or click Edit Config in the menu bar) to customize look, hotkey, folders, and commands.
  EOS
end
