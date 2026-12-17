#!/bin/zsh
# Build UsageBar.app and install it to ~/Applications (or the folder given as $1).
set -euo pipefail
cd "${0:A:h}"
dest="${1:-$HOME/Applications}"
swift build -c release
bin="$(swift build -c release --show-bin-path)/UsageBar"
app="build/UsageBar.app"
rm -rf "$app" && mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/UsageBar"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.usagebar</string>
  <key>CFBundleName</key><string>UsageBar</string>
  <key>CFBundleExecutable</key><string>UsageBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
mkdir -p "$dest"
pkill -x UsageBar 2>/dev/null || true
for _ in {1..50}; do pgrep -x UsageBar >/dev/null || break; sleep 0.1; done
rm -rf "$dest/UsageBar.app" && cp -R "$app" "$dest/"
# A just-replaced bundle can fail its first launch (-600) until LaunchServices catches up.
for _ in 1 2 3 4 5; do
  open "$dest/UsageBar.app" 2>/dev/null && sleep 1 && pgrep -x UsageBar >/dev/null && break
  sleep 1
done
pgrep -x UsageBar >/dev/null || { echo "UsageBar did not start" >&2; exit 1; }
echo "Installed $dest/UsageBar.app"
