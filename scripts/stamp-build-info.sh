#!/bin/bash
# Xcode build phase: write the commit count and short SHA into the BUILT Info.plist (never the source one).
# Without git, the plist keeps its defaults and the build still passes.
PLIST="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
cd "$SRCROOT" || exit 0
COUNT="$(git rev-list --count HEAD 2>/dev/null)" || exit 0
SHA="$(git rev-parse --short HEAD 2>/dev/null)" || exit 0
[ -n "$(git status --porcelain 2>/dev/null)" ] && SHA="$SHA-dirty"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $COUNT" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :DSGitCommit string $SHA" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :DSGitCommit $SHA" "$PLIST"
