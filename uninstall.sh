#!/bin/zsh
# Remove the LaunchAgent and stop wow-span. The repo folder is left alone.
dir=${0:A:h}
launchctl bootout gui/$(id -u)/com.scottlandes.wow-span 2>/dev/null
rm -f ~/Library/LaunchAgents/com.scottlandes.wow-span.plist
pkill -x wow-span
# The helper and the watcher share their state in this folder: the published canvas and the
# chosen game install are ours to remove.
rm -f "$dir/.wow-span-canvas" "$dir/.wow-span-gamedir"
echo "Uninstalled. Cleaned $dir."
