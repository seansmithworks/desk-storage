---
name: verify
description: Verify the Disk Storage macOS menu bar app (AppKit NSStatusItem, disk free-space tray with popover). Use after changing anything under DiskStorage/ to confirm it builds, launches, shows "N GB free" on the status item, lists its right-click menu, opens the popover, and quits cleanly.
---

# verify: Disk Storage

Surface: macOS menu bar app (LSUIElement, no Dock icon). Driver: `.claude/skills/verify/run.sh`. Evidence dir: `$TMPDIR/diskstorage-verify/` (falls back to `/tmp`; `run.sh up` prints the resolved path as `evidence=`). Build output: `$TMPDIR/diskstorage-verify-dd` (separate DerivedData, so a reviewer's `xcodebuild` in the repo never collides).

## Launch
`run.sh up` builds Debug (`xcodebuild -project DiskStorage.xcodeproj -scheme DiskStorage -derivedDataPath $TMPDIR/diskstorage-verify-dd`), then launches that exact `.app` with `open -n`. Prints `UP pid=...`. Refuses to start if another Disk Storage (e.g. an installed copy) is running; it never kills one. `DiskStorage.xcodeproj` is gitignored; run `xcodegen generate` first if it is missing.

## Doctor
`run.sh doctor`: recorded pid alive and is our build, the status item exists, and its accessibility description matches `N GB free`. Prints `OK pid=...: Disk Storage: 123 GB free`.

## Drive
- `run.sh menu`: Control-clicks the status item, prints the menu item names (expect `Track Folder…`, `Launch at Login`, `Quit Disk Storage`, plus `Stop Tracking` once folders are tracked), then presses Esc.
- `run.sh popover`: left-clicks the status item, screenshots the popover frame to `popover.png` in the evidence dir, then closes it. Look at the image; the file existing proves nothing.

## Click safety
Every synthesized click goes through the compiled `click` helper, which takes the target point plus the frame it must land in and exits 3 without clicking if the point is outside. The frame is re-read from System Events immediately before each click. Only the Disk Storage status item (and its popover frame) is ever a target. A skipped click prints `SKIP`. Never click elsewhere.

## Gotchas
- Needs Accessibility permission for the calling terminal; exit 2 / `BLOCKED` means it is missing. Report it; do not change system settings.
- `AXShowMenu` does not open the menu (no menu is attached until a right/ctrl click); use `menu`.
- `screencapture` does not render an open NSMenu, so the AX item list is the menu evidence.
- App is sandboxed and ad-hoc signed; no side effects beyond its own preferences.

## Teardown
`run.sh down` quits the recorded pid and confirms no Disk Storage build process remains.
