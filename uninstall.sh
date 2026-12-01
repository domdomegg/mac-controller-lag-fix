#!/bin/sh
launchctl bootout gui/$(id -u)/me.adamjones.padfix 2>/dev/null || true
rm -f ~/Library/LaunchAgents/me.adamjones.padfix.plist ~/.local/bin/padfix
echo "padfix removed"
