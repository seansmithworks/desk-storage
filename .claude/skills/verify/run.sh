#!/bin/bash
# Mechanical verify steps for Disk Storage (menu bar disk tray). Usage: run.sh up|doctor|menu|popover|down
set -u
REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
TMPBASE="${TMPDIR:-/tmp}"; TMPBASE="${TMPBASE%/}"
EV="$TMPBASE/diskstorage-verify"
DD="$TMPBASE/diskstorage-verify-dd"
APP="$DD/Build/Products/Debug/DiskStorage.app"
BIN="$APP/Contents/MacOS/DiskStorage"
PIDF="$EV/pid"
mkdir -p "$EV"

ours_pid() { pgrep -f "$BIN" | head -1; }

# Status item frame "x y w h" (live read), or empty.
item_frame() {
  osascript -e 'tell application "System Events" to tell process "DiskStorage" to get {position, size} of menu bar item 1 of menu bar 2' 2>"$EV/osascript.log" \
    | awk -F', ' 'NF==4{print $1, $2, $3, $4}'
}
# Popover frame "x y w h", or empty.
popover_frame() {
  osascript -e 'tell application "System Events" to tell process "DiskStorage" to get {position, size} of pop over 1 of menu bar item 1 of menu bar 2' 2>/dev/null \
    | awk -F', ' 'NF==4{print $1, $2, $3, $4}'
}

build_click() {
  cat > "$EV/click.swift" <<'SW'
import CoreGraphics
import Foundation
// usage: click X Y RX RY RW RH [ctrl]  -- clicks only if (X,Y) is inside the rect; else exit 3 without clicking.
let a = CommandLine.arguments.compactMap { Double($0) }
guard a.count == 6 else { FileHandle.standardError.write(Data("bad args\n".utf8)); exit(64) }
let (x, y, rx, ry, rw, rh) = (a[0], a[1], a[2], a[3], a[4], a[5])
guard rw > 0, rh > 0, x >= rx, x <= rx + rw, y >= ry, y <= ry + rh else { print("SKIP: point outside frame"); exit(3) }
let ctrl = CommandLine.arguments.last == "ctrl"
let p = CGPoint(x: x, y: y)
for t in [CGEventType.leftMouseDown, .leftMouseUp] {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
    if ctrl { e.flags = .maskControl }
    e.post(tap: .cghidEventTap)
    usleep(80000)
}
SW
  swiftc -o "$EV/click" "$EV/click.swift" 2>"$EV/swiftc.log" || { echo "FAIL: swiftc, see $EV/swiftc.log"; return 1; }
}

# click_item [ctrl]: re-read the status item frame, click its center only if inside that frame.
click_item() {
  local F; F="$(item_frame)"
  [ -n "$F" ] || { echo "BLOCKED: no status item frame: $(cat "$EV/osascript.log")"; return 2; }
  set -- $F
  local X Y; X="$(awk "BEGIN{print $1+$3/2}")"; Y="$(awk "BEGIN{print $2+$4/2}")"
  "$EV/click" "$X" "$Y" "$1" "$2" "$3" "$4" "${CLICK_MOD:-}"
}

case "${1:-}" in
up)
  [ -n "$(ours_pid)" ] && { echo "FAIL: our DiskStorage already running (pid $(ours_pid)); run down first"; exit 1; }
  pgrep -x DiskStorage >/dev/null && { echo "FAIL: another DiskStorage is running (pid $(pgrep -x DiskStorage | head -1)); quit it first, not touching it"; exit 1; }
  ( cd "$REPO" && xcodebuild -project DiskStorage.xcodeproj -scheme DiskStorage -configuration Debug -derivedDataPath "$DD" build ) > "$EV/build.log" 2>&1
  grep -q "BUILD SUCCEEDED" "$EV/build.log" || { echo "FAIL: build, see $EV/build.log"; exit 1; }
  open -n "$APP"
  for i in $(seq 1 20); do [ -n "$(ours_pid)" ] && break; sleep 0.5; done
  P="$(ours_pid)"; [ -n "$P" ] || { echo "FAIL: DiskStorage did not start"; exit 1; }
  echo "$P" > "$PIDF"; sleep 1.5
  echo "UP pid=$P evidence=$EV"
  ;;
doctor)
  P="$(cat "$PIDF" 2>/dev/null)"
  [ -n "$P" ] && kill -0 "$P" 2>/dev/null || { echo "FAIL: recorded pid not alive"; exit 1; }
  ps -p "$P" -o command= | grep -q "$BIN" || { echo "FAIL: pid $P is not our build"; exit 1; }
  D="$(osascript -e 'tell application "System Events" to tell process "DiskStorage" to get description of menu bar item 1 of menu bar 2' 2>"$EV/osascript.log")" \
    || { echo "BLOCKED: no status item / no Accessibility: $(cat "$EV/osascript.log")"; exit 2; }
  echo "$D" | grep -Eq '[0-9.,]+ ?[KMGT]?B free' || { echo "FAIL: description lacks 'N GB free': $D"; exit 1; }
  echo "OK pid=$P: $D"
  ;;
menu)
  build_click || exit 1
  CLICK_MOD=ctrl click_item; RC=$?
  [ $RC = 0 ] || { [ $RC = 3 ] && exit 3; exit $RC; }
  ITEMS=""
  for i in $(seq 1 15); do
    ITEMS="$(osascript -e 'tell application "System Events" to tell process "DiskStorage" to get name of every menu item of menu 1 of menu bar item 1 of menu bar 2' 2>/dev/null)" && break
    ITEMS=""; sleep 0.3
  done
  osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1
  [ -n "$ITEMS" ] || { echo "FAIL: menu did not open"; exit 1; }
  echo "$ITEMS"
  ;;
popover)
  build_click || exit 1
  CLICK_MOD= click_item; RC=$?
  [ $RC = 0 ] || exit $RC
  PF=""
  for i in $(seq 1 15); do PF="$(popover_frame)"; [ -n "$PF" ] && break; sleep 0.3; done
  [ -n "$PF" ] || { echo "FAIL: popover did not appear"; exit 1; }
  sleep 0.5
  set -- $PF
  screencapture -x -R "$1,$2,$3,$4" "$EV/popover.png" || { echo "FAIL: screencapture"; exit 1; }
  echo "POPOVER frame=$PF screenshot=$EV/popover.png"
  # Close: Esc first; if it is still up, re-click the status item (guarded).
  osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1; sleep 0.5
  if [ -n "$(popover_frame)" ]; then CLICK_MOD= click_item >/dev/null; sleep 0.5; fi
  ;;
down)
  RC=0
  P="$(cat "$PIDF" 2>/dev/null)"
  if [ -n "$P" ] && ps -p "$P" -o command= 2>/dev/null | grep -q "$BIN"; then
    kill "$P"; for i in $(seq 1 20); do kill -0 "$P" 2>/dev/null || break; sleep 0.25; done
  fi
  [ -z "$(ours_pid)" ] || { echo "FAIL: still running (pid $(ours_pid))"; RC=1; }
  [ "$RC" = 0 ] && echo "DOWN clean, no DiskStorage build process left"
  exit "$RC"
  ;;
*) echo "usage: run.sh up|doctor|menu|popover|down"; exit 64;;
esac
