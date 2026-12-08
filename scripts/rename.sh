#!/bin/bash
# Renames the app everywhere in the repo: display name, targets, folders, bundle id, scripts, docs.
#   scripts/rename.sh NewName
# The current name is read from project.yml. "Name" and "name" spellings are both replaced
# (com.seansmith.<name> follows the lowercase one). The repo's own folder is left for you to rename.
# Note: a new bundle id means fresh settings and a new Launch at Login entry on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

NEW=${1:-}
[[ "$NEW" =~ ^[A-Z][A-Za-z0-9]*$ ]] || { echo "usage: scripts/rename.sh NewName  (letters/digits, leading capital)" >&2; exit 64; }
OLD=$(awk '/^name:/ {print $2; exit}' project.yml)
[ -n "$OLD" ] || { echo "rename: no name: in project.yml" >&2; exit 1; }
[ "$OLD" != "$NEW" ] || { echo "rename: already named $NEW"; exit 0; }
old_lc=$(echo "$OLD" | tr '[:upper:]' '[:lower:]')
new_lc=$(echo "$NEW" | tr '[:upper:]' '[:lower:]')

# 1. Contents of every tracked text file (binary files such as PNGs are skipped).
git ls-files -z | xargs -0 grep -IlE "$OLD|$old_lc" 2>/dev/null | while IFS= read -r f; do
  sed -i '' -e "s/$OLD/$NEW/g" -e "s/$old_lc/$new_lc/g" "$f"
done

# 2. Paths: files and folders with the name in them, deepest first so parents move last.
git ls-files | awk -v o="$OLD" '{ n = split($0, p, "/"); path = ""; for (i = 1; i <= n; i++) { path = (i == 1 ? p[i] : path "/" p[i]); if (index(p[i], o)) print path } }' \
  | sort -u | awk -F/ '{ print NF "\t" $0 }' | sort -rn | cut -f2- | while IFS= read -r path; do
    base=$(basename "$path"); dir=$(dirname "$path")
    dest="${base//$OLD/$NEW}"; [ "$dir" = "." ] || dest="$dir/$dest"
    git mv "$path" "$dest"
  done

# 3. Regenerate the Xcode project.
xcodegen generate
echo "Renamed $OLD to $NEW. Open $NEW.xcodeproj, or run: xcodebuild -project $NEW.xcodeproj -scheme $NEW test"
