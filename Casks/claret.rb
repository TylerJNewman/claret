cask "claret" do
  version "0.16.1"
  sha256 "fe5444b16eec21215e08af5f2e000e1bd1ffe002d18f6c5587237cd2cedb10b9"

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
    "~/Library/Preferences/com.tylerjnewman.claret.plist",
  ]

  caveats <<~EOS
    Claret is ad-hoc signed; this cask clears the quarantine attribute automatically.
    After an update, if Claret can't see your screen, remove it under System Settings > Privacy & Security >
    Screen & System Audio Recording with the minus button, add it again with the plus button, then reopen it.
    To use Cmd+Space, disable Show Spotlight search in System Settings > Keyboard > Keyboard Shortcuts > Spotlight.
    Press Cmd+, in Claret (or click Edit Config in the menu bar) to customize look, hotkey, folders, and commands.
  EOS
end
