approvals="$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
for client in "$HOME/Applications/Claret.app/Contents/MacOS/claret" com.tylerjnewman.claret \
  "$HOME/.local/state/claret/running/mark/Mark.app/Contents/MacOS/mark" com.tylerjnewman.claret.mark; do
  defaults write "$approvals" "$client" -date "3024-01-01 00:00:00 +0000"
done
killall cfprefsd replayd 2>/dev/null || true
