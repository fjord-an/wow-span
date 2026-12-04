#!/bin/zsh
# Install the watcher that runs the helper while Offhand is on.
#
# A release archive already contains the signed app bundles, so installing must not need
# Xcode or the Command Line Tools. Build only when the bundles are missing, or when the
# caller asks for it with --build.
set -e
dir=${0:A:h}
build=0
[[ $1 == --build ]] && build=1
if (( build )) || [[ ! -d "$dir/WowSpan.app" || ! -d "$dir/WowSpan Control.app" ]]; then
  "$dir/build.sh"
else
  echo "Using the bundled WowSpan.app. Pass --build to rebuild it from source."
fi
plist=~/Library/LaunchAgents/com.scottlandes.wow-span.plist
cat > $plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.scottlandes.wow-span</string>
  <key>ProgramArguments</key><array><string>/bin/zsh</string><string>$dir/wow-span-watch.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict></plist>
PLIST
launchctl bootout gui/$(id -u)/com.scottlandes.wow-span 2>/dev/null || true
launchctl bootstrap gui/$(id -u) $plist
echo "Installed. Allow $dir/WowSpan.app in Screen & System Audio Recording and Accessibility in System Settings."
echo "Open $dir/WowSpan Control.app or use the WoW Span menu bar item to manage the helper."
echo "Keep this folder where it is: the helper and the watcher share state in it."
echo "The watcher keeps running; after a startup failure, the next WoW launch tries the helper again. See $dir/run.log."
