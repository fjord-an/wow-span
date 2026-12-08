#!/bin/zsh
# Install the watcher that runs the helper while Offhand is on.
#
# A release archive already contains the signed app bundles, so installing must not need
# Xcode or the Command Line Tools. Build only when the bundles are missing, or when the
# caller asks for it with --build.
set -e
dir=${0:A:h}
build=0
grant=0
if [[ $1 == --build ]]; then build=1; fi
if [[ $1 == --grant ]]; then grant=1; fi
if (( build )) || [[ ! -d "$dir/WowSpan.app" || ! -d "$dir/WowSpan Control.app" ]]; then
  "$dir/build.sh"
else
  echo "Using the bundled WowSpan.app. Pass --build to rebuild it from source."
fi
agents=~/Library/LaunchAgents
mkdir -p "$agents"
plist=$agents/com.scottlandes.wow-span.plist
# The plist is built with plutil, so a path with a space or an ampersand in it cannot turn
# into broken XML. It is written next to its destination, checked, and only then moved into
# place: launchctl is never handed a plist that does not parse.
tmp=$plist.wowspan.$$
/usr/bin/plutil -create xml1 "$tmp"
/usr/bin/plutil -insert Label -string com.scottlandes.wow-span "$tmp"
/usr/bin/plutil -insert ProgramArguments -array "$tmp"
/usr/bin/plutil -insert ProgramArguments.0 -string /bin/zsh "$tmp"
/usr/bin/plutil -insert ProgramArguments.1 -string "$dir/wow-span-watch.sh" "$tmp"
/usr/bin/plutil -insert RunAtLoad -bool true "$tmp"
/usr/bin/plutil -insert KeepAlive -bool true "$tmp"
if ! /usr/bin/plutil -lint "$tmp"; then
  rm -f "$tmp"
  echo "The LaunchAgent file did not parse; nothing was changed."
  exit 1
fi
mv -f "$tmp" "$plist"
launchctl bootout gui/$(id -u)/com.scottlandes.wow-span 2>/dev/null || true
launchctl bootstrap gui/$(id -u) $plist
if (( grant )) && [[ -x "$dir/WowSpan.app/Contents/MacOS/wow-span" ]]; then
  # Ask macOS for Screen Recording and Accessibility, and open the matching settings panes.
  "$dir/WowSpan.app/Contents/MacOS/wow-span" --grant
fi
echo "Installed. Allow $dir/WowSpan.app in Screen & System Audio Recording and Accessibility in System Settings."
echo "Open $dir/WowSpan Control.app or use the WoW Span menu bar item to manage the helper."
echo "Keep this folder where it is: the helper and the watcher share state in it."
echo "The watcher keeps running; after a startup failure, the next WoW launch tries the helper again. See $dir/run.log."
