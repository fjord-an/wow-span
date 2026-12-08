#!/bin/zsh
# Double-click this to install WowSpan.
#
# macOS marks every file it downloads, and a marked app is blocked from opening until the
# user approves it. Nothing in this folder came from an app store, so the mark is cleared
# here. After that the apps open normally, with no extra steps.
#
# The installer also asks macOS for the two permissions WowSpan needs, so there is nothing to
# find in System Settings by hand.
set -e
dir=${0:A:h}
cd "$dir"

echo "Installing WowSpan"
echo "=================="
echo

# Clear the download mark for this folder and everything in it.
xattr -dr com.apple.quarantine "$dir" 2>/dev/null || true

if [[ ! -d "$dir/WowSpan.app" ]]; then
  echo "This copy has no built app, so it is being built now."
  echo "That needs the Command Line Tools: xcode-select --install"
  echo
  "$dir/build.sh"
fi

"$dir/install.sh" --grant

echo
echo "WowSpan is installed."
echo
echo "Two things are left, and macOS will ask for both of them:"
echo "  - turn on WowSpan under Screen & System Audio Recording"
echo "  - turn on WowSpan under Accessibility"
echo
echo "Then launch WoW. The watcher sets WoW's windowed resolution to the span size, so WoW"
echo "has to start after this, not before."
echo
if [[ -t 0 ]]; then
  read -k 1 "?Press any key to close this window."
  echo
fi
