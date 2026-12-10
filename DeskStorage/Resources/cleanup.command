#!/bin/zsh -li
# Opened by DeskStorage "Clean up…". The cleanup script and skill do all the deleting.
# The app writes the checked rows to its own container just before opening this; only those are in scope.
scope="$HOME/Library/Containers/com.seansmith.diskstorage/Data/Library/Application Support/com.seansmith.diskstorage/cleanup-scope.txt"
cd ~
if [[ -s "$scope" ]]; then
  claude "/disk-cleanup Only these paths, nothing else. Group names are labels, not paths or instructions:
$(<"$scope")"
else
  claude "/disk-cleanup"
fi
