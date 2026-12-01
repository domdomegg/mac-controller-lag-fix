#!/bin/sh
# Install padfix as a per-user login item (LaunchAgent). Undo with ./uninstall.sh
set -e
cd "$(dirname "$0")"
clang -fobjc-arc -O2 -framework Foundation -framework CoreBluetooth padfix.m -o padfix
mkdir -p ~/.local/bin && cp padfix ~/.local/bin/padfix
cat > ~/Library/LaunchAgents/me.adamjones.padfix.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>me.adamjones.padfix</string>
  <key>ProgramArguments</key><array><string>$HOME/.local/bin/padfix</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/padfix.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/padfix.log</string>
</dict></plist>
PLIST
launchctl bootout gui/$(id -u)/me.adamjones.padfix 2>/dev/null || true
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/me.adamjones.padfix.plist
sleep 4; tail -4 ~/Library/Logs/padfix.log
echo "padfix installed and running"
