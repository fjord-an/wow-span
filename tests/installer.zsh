#!/bin/zsh
# Tests for the installer. Run with: /bin/zsh tests/installer.zsh
#
# The installer writes a LaunchAgent and hands it to launchctl. The tests run it from a
# checkout whose path has a space and an ampersand in it - the case a hand-written plist
# breaks - with a fake launchctl that records every call.
set -e
here=${0:A:h}
repo=${here:h}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

checks=0
failures=0
ok() { checks=$((checks + 1)); print "ok - $1" }
bad() {
  checks=$((checks + 1))
  failures=$((failures + 1))
  print -u2 "not ok - $1"
  print -u2 "  $2"
}
check() {
  if [[ $2 == $3 ]]; then ok "$1"; else bad "$1" "expected ${(qqq)2}, got ${(qqq)3}"; fi
}

# A checkout in a folder whose name breaks hand-written XML.
checkout="$tmp/check out & test"
mkdir -p "$checkout"
# The installer resolves its own path, so the test compares the resolved one.
checkout=${checkout:A}
cp "$repo/install.sh" "$checkout/install.sh"
cp "$repo/wow-span-watch.sh" "$checkout/wow-span-watch.sh"
# The bundles are already built: the installer must not need a compiler.
mkdir -p "$checkout/WowSpan.app/Contents/MacOS" "$checkout/WowSpan Control.app/Contents/MacOS"
# A helper that records how it was called, so the grant request can be checked.
grantlog="$tmp/grant.log"
cat > "$checkout/WowSpan.app/Contents/MacOS/wow-span" <<'FAKE'
#!/bin/zsh
print -r -- "$*" >> "$GRANT_LOG"
FAKE
chmod +x "$checkout/WowSpan.app/Contents/MacOS/wow-span"

# A fake launchctl that records what it was asked to do, and complains when it is handed a
# plist that does not parse.
bin="$tmp/bin"
mkdir -p "$bin"
log="$tmp/launchctl.log"
cat > "$bin/launchctl" <<'FAKE'
#!/bin/zsh
print -r -- "$*" >> "$LAUNCHCTL_LOG"
plist=$HOME/Library/LaunchAgents/com.scottlandes.wow-span.plist
if [[ ! -f $plist ]] || ! /usr/bin/plutil -lint "$plist" > /dev/null 2>&1; then
  print -r -- "INVALID PLIST" >> "$LAUNCHCTL_LOG"
fi
exit 0
FAKE
chmod +x "$bin/launchctl"
cat > "$bin/pkill" <<'FAKE'
#!/bin/zsh
[[ $# == 2 && $1 == -x && $2 == wow-span ]]
FAKE
chmod +x "$bin/pkill"

export HOME="$tmp/home"
mkdir -p "$HOME"
export LAUNCHCTL_LOG="$log"
export GRANT_LOG="$grantlog"
PATH="$bin:$PATH" /bin/zsh "$checkout/install.sh" > "$tmp/install.out" 2>&1 || {
  print -u2 "the installer failed:"
  cat "$tmp/install.out"
  exit 1
}

plist=$HOME/Library/LaunchAgents/com.scottlandes.wow-span.plist
if [[ -f $plist ]]; then ok "the LaunchAgent is written"; else bad "the LaunchAgent is written" "no $plist"; fi
if /usr/bin/plutil -lint "$plist" > /dev/null 2>&1; then ok "the LaunchAgent parses"; else bad "the LaunchAgent parses" "plutil -lint failed"; fi

arguments=$(/usr/bin/plutil -extract ProgramArguments xml1 -o - "$plist")
watcher=$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$plist")
check "the plist points at the checkout" "$checkout/wow-span-watch.sh" "$watcher"
if print -r -- "$arguments" | grep -q "check out &amp; test"; then
  ok "the path is escaped in the plist"
else
  bad "the path is escaped in the plist" "$arguments"
fi
label=$(/usr/bin/plutil -extract Label raw -o - "$plist")
check "the label is the service name" "com.scottlandes.wow-span" "$label"

if [[ -f $log ]]; then
  ok "launchctl was called"
else
  bad "launchctl was called" "no $log"
fi
if grep -q "INVALID PLIST" "$log" 2>/dev/null; then
  bad "no launchctl call before the plist is valid" "$(cat "$log")"
else
  ok "no launchctl call before the plist is valid"
fi
if grep -q "bootstrap" "$log" 2>/dev/null; then
  ok "the agent is bootstrapped"
else
  bad "the agent is bootstrapped" "$(cat "$log")"
fi

# The uninstaller takes the shared state with it.
print -r -- "1234 2528x1080" > "$checkout/.wow-span-canvas"
print -r -- "/Applications/World of Warcraft" > "$checkout/.wow-span-gamedir"
cp "$repo/uninstall.sh" "$checkout/uninstall.sh"
PATH="$bin:$PATH" /bin/zsh "$checkout/uninstall.sh" > "$tmp/uninstall.out" 2>&1
if [[ ! -f $checkout/.wow-span-canvas && ! -f $checkout/.wow-span-gamedir ]]; then
  ok "the shared state is removed"
else
  bad "the shared state is removed" "the files are still there"
fi
if grep -q "$checkout" "$tmp/uninstall.out"; then
  ok "the cleaned folder is printed"
else
  bad "the cleaned folder is printed" "$(cat "$tmp/uninstall.out")"
fi

# The double-clickable installer: macOS marks downloads, so it clears the flag, installs the
# watcher and asks macOS for the two permissions.
if [[ -f "$repo/Install WowSpan.command" ]]; then
  ok "the archive carries a double-clickable installer"
else
  bad "the archive carries a double-clickable installer" "no Install WowSpan.command in the repo"
fi
cp "$repo/Install WowSpan.command" "$checkout/Install WowSpan.command" 2>/dev/null
chmod +x "$checkout/Install WowSpan.command" 2>/dev/null
xattr -w com.apple.quarantine '0081;test;Test;' "$checkout" 2>/dev/null
rm -f "$grantlog"
PATH="$bin:$PATH" /bin/zsh "$checkout/Install WowSpan.command" > "$tmp/command.out" 2>&1 || {
  print -u2 "the double-clickable installer failed:"
  cat "$tmp/command.out"
  exit 1
}
if xattr -p com.apple.quarantine "$checkout" > /dev/null 2>&1; then
  bad "the installer clears the quarantine flag" "the flag is still set"
else
  ok "the installer clears the quarantine flag"
fi
if [[ -f $HOME/Library/LaunchAgents/com.scottlandes.wow-span.plist ]]; then
  ok "the installer installs the watcher"
else
  bad "the installer installs the watcher" "no LaunchAgent was written"
fi
if grep -q -- "--grant" "$grantlog" 2>/dev/null; then
  ok "the installer asks macOS for the permissions"
else
  bad "the installer asks macOS for the permissions" "the helper was not asked to grant: $(cat "$grantlog" 2>/dev/null)"
fi

print "1..$checks"
if (( failures )); then
  print -u2 "$failures of $checks checks failed"
  exit 1
fi
print "all $checks checks passed"
