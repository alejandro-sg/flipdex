#!/bin/sh
# Measures popup speed, idle memory and idle CPU on a throwaway history. Never touches your real one.
# Set CLIPBOARD_SHOTS to a folder to also save pictures of the popup.
set -eu
cd "$(dirname "$0")/.."
swift build -c release -Xswiftc -DDEV --scratch-path .build/dev >/dev/null
bin=.build/dev/release/Flipdex
export CLIPBOARD_DIR="$(mktemp -d)" CLIPBOARD_PASTEBOARD=clipboard.bench CLIPBOARD_BENCH=1
"$bin" mcp </dev/null
sqlite3 "$CLIPBOARD_DIR/history.sqlite" "
  WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<1000)
  INSERT INTO clips(hash,kind,app,bundle,used,secret,chars,size,preview,text)
  SELECT randomblob(32),'text','Safari','com.apple.Safari',unixepoch()-i*90,0,2000,2000,
    'clip '||i||' deploy notes', 'clip '||i||' deploy notes '||hex(randomblob(1000)) FROM n;"
"$bin" >"$CLIPBOARD_DIR/log" & pid=$!
trap 'kill $pid 2>/dev/null; rm -rf "$CLIPBOARD_DIR"' EXIT
sleep 8
cat "$CLIPBOARD_DIR/log"
echo "memory after 20 openings:$(footprint -p $pid | sed -n 's/.*phys_footprint://p' | head -1)"
before=$(ps -o cputime= -p $pid); sleep 20
echo "CPU time over 20 s idle: $before to $(ps -o cputime= -p $pid)"
