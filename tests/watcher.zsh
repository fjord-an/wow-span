#!/bin/zsh
# Tests for the watcher's rules. Run with: /bin/zsh tests/watcher.zsh
#
# The watcher runs for ever, so the tests source its preamble and call the rules with a
# temporary HOME, a stubbed Spotlight and a synthetic game install. Every case checks the exact
# file content or the exact command, not just that nothing crashed.
set -e
here=${0:A:h}
watcher="$here/../wow-span-watch.sh"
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
check() {  # check <name> <expected> <actual>
  if [[ $2 == $3 ]]; then ok "$1"; else bad "$1" "expected ${(qqq)2}, got ${(qqq)3}"; fi
}
check_file() {  # check_file <name> <expected file> <actual file>
  if diff -u "$2" "$3" > /tmp/wow-span-watcher.diff 2>&1; then
    ok "$1"
  else
    bad "$1" "$(cat /tmp/wow-span-watcher.diff)"
  fi
}

# A stubbed Spotlight and preferences database, so the test never touches the real ones.
spotlight=()
mdfind() { print -rl -- $spotlight }
defaults() {
  if [[ $1 == read ]]; then print -r -- ${SPAN_ENABLED:-1}; return 0; fi
  return 1
}

# The watcher's preamble: everything above the main loop.
source <(awk '/^while true; do$/ {exit} {print}' "$watcher")

export HOME="$tmp/home"
mkdir -p "$HOME"
dir="$tmp/app"
mkdir -p "$dir"

# A game install: the client bundle next to the WTF folder.
make_install() {
  local root=$1
  mkdir -p "$root/WTF/Account/ACC1/SavedVariables"
  mkdir -p "$root/World of Warcraft.app"
}

# --- Finding the game -------------------------------------------------------

# A missing ~/Games/World of Warcraft must not be offered as a candidate: the glob would
# otherwise hand the literal pattern to the caller.
spotlight=()
roots=("${(@f)$(game_roots)}")
literal=()
for root in "${roots[@]}"; do
  [[ $root == *'*'* ]] && literal+=("$root")
done
check "no literal glob is offered" "" "${(j:,:)literal}"

# A Spotlight path with spaces in it.
spaced="$tmp/With Space/World of Warcraft"
make_install "$spaced"
spotlight=("$spaced/World of Warcraft.app")
roots=("${(@f)$(game_roots)}")
check "a Spotlight path with spaces is found" "$spaced" "${roots[1]}"

# The install the user picked wins over the one we find ourselves.
other="$tmp/Other Install"
make_install "$other"
print -r -- "$other" > "$dir/.wow-span-gamedir"
auto_game_dir=""
if resolve_game_dir ""; then resolved=$game_dir; else resolved=""; fi
check "the chosen install wins" "$other" "$resolved"

# Removing the override returns to automatic discovery.
rm -f "$dir/.wow-span-gamedir"
auto_game_dir=""
if resolve_game_dir ""; then resolved=$game_dir; else resolved=""; fi
check "removing the override returns to discovery" "$spaced" "$resolved"

# An automatic install that was deleted is found again.
auto_game_dir="$tmp/Deleted Install"
rm -rf "$tmp/Deleted Install"
if resolve_game_dir ""; then resolved=$game_dir; else resolved=""; fi
check "a deleted automatic install is found again" "$spaced" "$resolved"

# Two valid installs are not a guess: the user picks one in WowSpan Control.
spotlight=("$spaced/World of Warcraft.app" "$other/World of Warcraft.app")
auto_game_dir=""
rm -f "$dir/.wow-span-gamedir"
if resolve_game_dir ""; then resolved=$game_dir; else resolved=""; fi
check "two candidates are left to the user" "" "$resolved"

# --- Offhand's switch --------------------------------------------------------

wtf="$spaced/WTF"
mkdir -p "$wtf/Account/ACC2/SavedVariables"
print -r -- '["enabled"] = true' > "$wtf/Account/ACC1/SavedVariables/Offhand.lua"
print -r -- '["enabled"] = false' > "$wtf/Account/ACC2/SavedVariables/Offhand.lua"
if offhand_on; then on=yes; else on=no; fi
check "one disabled account is not enough" "yes" "$on"

print -r -- '["enabled"] = false' > "$wtf/Account/ACC1/SavedVariables/Offhand.lua"
if offhand_on; then on=yes; else on=no; fi
check "two disabled accounts turn it off" "no" "$on"

print -r -- '["enabled"] = false   ' > "$wtf/Account/ACC1/SavedVariables/Offhand.lua"
if offhand_on; then on=yes; else on=no; fi
check "trailing whitespace is tolerated" "no" "$on"

rm -f "$wtf/Account/ACC1/SavedVariables/Offhand.lua" "$wtf/Account/ACC2/SavedVariables/Offhand.lua"
if offhand_on; then on=yes; else on=no; fi
check "no saved settings means not disabled" "yes" "$on"

# --- The game's own settings -------------------------------------------------

wtf="$spaced/WTF"
print -r -- '["enabled"] = true' > "$wtf/Account/ACC1/SavedVariables/Offhand.lua"
cat > "$wtf/Config.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "1920x1080"
SET HardwareCursor "0"
CFG
cat > "$tmp/expected-pinned.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "2528x1080"
SET HardwareCursor "1"
CFG
cat > "$tmp/expected-original.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "1920x1080"
SET HardwareCursor "0"
CFG

# The game is not running.
wow_pid() { print -r -- "" }
# The helper publishes its canvas.
print -r -- "4242 2528x1080" > "$dir/.wow-span-canvas"

pin_window "4242"
check_file "the canvas size is written to the game" "$tmp/expected-pinned.wtf" "$wtf/Config.wtf"

restore_cvars
check_file "the original settings are put back" "$tmp/expected-original.wtf" "$wtf/Config.wtf"

# A key the game did not have is removed again, not left behind.
cat > "$wtf/Config.wtf" <<'CFG'
SET gxWindow "1"
CFG
rm -f "$wtf/Config.wtf.wowspan-backup" "$wtf/Config.wtf.wowspan-state"
pin_window "4242"
cat > "$tmp/expected-pinned-no-cursor.wtf" <<'CFG'
SET gxWindow "1"
SET HardwareCursor "1"
SET GxWindowedResolution "2528x1080"
CFG
check_file "the helper adds the settings it needs" "$tmp/expected-pinned-no-cursor.wtf" "$wtf/Config.wtf"
restore_cvars
cat > "$tmp/expected-restored-absent.wtf" <<'CFG'
SET gxWindow "1"
CFG
check_file "a key that was not there is removed again" "$tmp/expected-restored-absent.wtf" "$wtf/Config.wtf"

# Duplicated keys are collapsed into one.
cat > "$wtf/Config.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "1920x1080"
SET GxWindowedResolution "1600x900"
CFG
rm -f "$wtf/Config.wtf.wowspan-backup" "$wtf/Config.wtf.wowspan-state"
pin_window "4242"
cat > "$tmp/expected-collapsed.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "2528x1080"
SET HardwareCursor "1"
CFG
check_file "duplicate keys are collapsed" "$tmp/expected-collapsed.wtf" "$wtf/Config.wtf"

# A value the user changed by hand is left alone.
cat > "$wtf/Config.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "1920x1080"
SET HardwareCursor "0"
CFG
rm -f "$wtf/Config.wtf.wowspan-backup" "$wtf/Config.wtf.wowspan-state"
pin_window "4242"
cat > "$wtf/Config.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "2528x1080"
SET HardwareCursor "0"
CFG
restore_cvars
cat > "$tmp/expected-user-edit.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "1920x1080"
SET HardwareCursor "0"
CFG
check_file "a value the user changed is left alone" "$tmp/expected-user-edit.wtf" "$wtf/Config.wtf"

# Nothing is written while the game is running.
cat > "$wtf/Config.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "1920x1080"
CFG
rm -f "$wtf/Config.wtf.wowspan-backup" "$wtf/Config.wtf.wowspan-state"
cat > "$tmp/expected-untouched.wtf" <<'CFG'
SET gxWindow "1"
SET GxWindowedResolution "1920x1080"
CFG
wow_pid() { print -r -- "31337" }
pin_window "4242"
check_file "nothing is written while the game runs" "$tmp/expected-untouched.wtf" "$wtf/Config.wtf"
wow_pid() { print -r -- "" }

# Nothing is written when the published canvas is not from the running helper.
print -r -- "9999 2528x1080" > "$dir/.wow-span-canvas"
pin_window "4242"
check_file "a canvas from another helper is ignored" "$tmp/expected-untouched.wtf" "$wtf/Config.wtf"

print "1..$checks"
if (( failures )); then
  print -u2 "$failures of $checks checks failed"
  exit 1
fi
print "all $checks checks passed"
