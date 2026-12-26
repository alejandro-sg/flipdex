#!/bin/sh
# Command Line Tools keep Swift Testing outside the default search path.
set -eu
cd "$(dirname "$0")/.."
f=/Library/Developer/CommandLineTools/Library/Developer
exec swift test -Xswiftc -F"$f/Frameworks" -Xlinker -F"$f/Frameworks" \
  -Xlinker -rpath -Xlinker "$f/Frameworks" -Xlinker -rpath -Xlinker "$f/usr/lib" "$@"
