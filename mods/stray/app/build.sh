#!/bin/sh
# Builds ~/Applications/Herdr Stray.app: the always-on-top window the "stray"
# mod opens for a popped-out pane. Needs Xcode Command Line Tools (swift).
set -eu
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/HerdrStray"
APP="$HOME/Applications/Herdr Stray.app"

# A running copy keeps the old binary: quit it (it reopens on the next pop-out).
pkill -f "Herdr Stray.app/Contents/MacOS/HerdrStray" 2>/dev/null || true

mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/HerdrStray"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>HerdrStray</string>
  <key>CFBundleIdentifier</key><string>io.github.la-flaneur.herdr-stray</string>
  <key>CFBundleName</key><string>Herdr Stray</string>
  <key>CFBundleDisplayName</key><string>Herdr Stray</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Signed locally (ad hoc), so macOS runs it without a Gatekeeper prompt.
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "built: $APP"
