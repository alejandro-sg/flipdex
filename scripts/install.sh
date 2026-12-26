#!/bin/sh
# Builds the app, puts it in /Applications and starts it. Your history and settings are kept.
set -eu
cd "$(dirname "$0")/.."
scripts/build.sh
app=/Applications/Flipdex.app
if [ -e "$app" ] && [ "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" != local.clipboard ]; then
  echo "$app is a different app. Nothing was changed." >&2
  exit 1
fi
osascript -e 'if application id "local.clipboard" is running then tell application id "local.clipboard" to quit' || true
sleep 1
rm -rf "$app"
cp -R build/Flipdex.app "$app"
open "$app"
echo "Installed $app"
