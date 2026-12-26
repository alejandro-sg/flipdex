#!/bin/sh
# Builds build/Flipdex.app. Signs with the "Flipdex Dev" certificate if it exists,
# so the Accessibility permission survives rebuilds. Otherwise signs ad hoc.
set -eu
cd "$(dirname "$0")/.."
swift build -c release
app=build/Flipdex.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp .build/release/Flipdex "$app/Contents/MacOS/Flipdex"
strip -x "$app/Contents/MacOS/Flipdex"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.alejandro-sg.flipdex</string>
  <key>CFBundleName</key><string>Flipdex</string>
  <key>CFBundleExecutable</key><string>Flipdex</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
P
if security find-identity -p codesigning | grep -q '"Flipdex Dev"'; then id="Flipdex Dev"; else id=-; fi
codesign --force --options runtime --sign "$id" "$app"
echo "$app (signed: $id)"
