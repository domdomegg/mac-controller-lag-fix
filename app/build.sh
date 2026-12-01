#!/bin/sh
# Build PadLag.app (ad-hoc signed) next to this script.
set -e; cd "$(dirname "$0")"
rm -rf PadLag.app; mkdir -p PadLag.app/Contents/MacOS
swiftc -O -parse-as-library PadLag.swift -o PadLag.app/Contents/MacOS/PadLag -framework IOKit -framework CoreBluetooth
cat > PadLag.app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>PadLag</string>
  <key>CFBundleIdentifier</key><string>me.adamjones.padlag</string>
  <key>CFBundleName</key><string>PadLag</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>PadLag asks macOS for low connection latency on your game controllers to fix input lag.</string>
  <key>NSAppleEventsUsageDescription</key><string>PadLag restarts the Bluetooth service to restore default settings.</string>
</dict></plist>
PLIST
codesign --force --sign - PadLag.app
echo built PadLag.app
