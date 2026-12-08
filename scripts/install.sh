#!/bin/bash
# Build Release and install to /Applications (ad-hoc signed, for this Mac only).
set -euo pipefail
cd "$(dirname "$0")/.."
NEW=/Applications/.DiskStorage.app.new
OLD=/Applications/.DiskStorage.app.old
trap 'rm -rf "$NEW"' EXIT

# Quit a running app by process name; fail if it won't exit.
quit_app() {
  pkill -x "$1" || true
  for i in $(seq 1 20); do pgrep -x "$1" >/dev/null || break; sleep 0.25; done
  if pgrep -x "$1" >/dev/null; then echo "$1 did not quit; aborting" >&2; exit 1; fi
}

xcodegen generate
xcodebuild -project DiskStorage.xcodeproj -scheme DiskStorage -configuration Release -derivedDataPath build -quiet build
quit_app DiskStorage
rm -rf "$NEW" "$OLD"
ditto build/Build/Products/Release/DiskStorage.app "$NEW"
[ -d /Applications/DiskStorage.app ] && mv /Applications/DiskStorage.app "$OLD"
if ! mv "$NEW" /Applications/DiskStorage.app; then
  [ -d "$OLD" ] && mv "$OLD" /Applications/DiskStorage.app
  echo "install failed; previous version restored" >&2
  exit 1
fi
rm -rf "$OLD"

open /Applications/DiskStorage.app
