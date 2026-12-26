#!/bin/sh
# Builds the app, puts it in /Applications and starts it. Your history and settings are kept.
set -eu
cd "$(dirname "$0")/.."
scripts/build.sh
app=/Applications/Flipdex.app
id=io.github.alejandro-sg.flipdex
old=local.clipboard  # the id before December 2026
if [ -e "$app" ]; then
  case "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" in
    "$id" | "$old") ;;
    *) echo "$app is a different app. Nothing was changed." >&2; exit 1 ;;
  esac
fi
for running in "$id" "$old"; do
  osascript -e "if application id \"$running\" is running then tell application id \"$running\" to quit" 2>/dev/null || true
done
tries=0
while pgrep -f "^$app/Contents/MacOS/Flipdex" >/dev/null; do
  tries=$((tries + 1))
  if [ $tries -gt 20 ]; then echo "Flipdex is still running. Quit it and try again." >&2; exit 1; fi
  sleep 0.5
done
# Bring over history and settings saved under the old name, unless there are new ones already.
data="$HOME/Library/Application Support"
if [ -e "$data/Clipboard/history.sqlite" ] && [ ! -e "$data/Flipdex" ]; then
  mv "$data/Clipboard" "$data/Flipdex"
  echo "Moved your history to $data/Flipdex"
fi
if defaults read "$old" >/dev/null 2>&1 && ! defaults read "$id" >/dev/null 2>&1; then
  defaults export "$old" - | defaults import "$id" -
fi
rm -rf "$app"
cp -R build/Flipdex.app "$app"
open "$app"
echo "Installed $app"
