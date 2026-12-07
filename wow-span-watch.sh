#!/bin/zsh
# Run by the LaunchAgent (see install.sh).
#
# A healthy helper stays resident while Offhand is on so the canvas is ready before WoW launches.
#
# The canvas sits to the LEFT of every physical screen, so Lan Mouse's edge barrier (which sits
# at the union box's right edge) stays on the real right edge of the desktop.
#
# Offhand's account-wide on/off switch, as WoW last saved it, decides whether we run at all.
#
# Everything above the main loop is the preamble: tests/watcher.zsh sources it and calls the
# functions with a temporary HOME, so the rules below are checked without a game.
dir=${0:A:h}
zmodload zsh/datetime
# macOS truncates process names at 16 characters ("World of Warcraf"), so
# pgrep -x 'World of Warcraft' never matches. Match the full path instead.
wow_pid() { pgrep -f 'World of Warcraft\.app/Contents/MacOS/World of Warcraft' | head -1; }
helper_pid() { pgrep -f 'WowSpan\.app/Contents/MacOS/wow-span' | head -1; }
# Offhand's account-wide on/off switch, as WoW last saved it.
#
# Offhand is only off when EVERY account's saved settings say so. A missing file, or an account
# with no Offhand settings at all, is not a decision: those count as "not explicitly disabled",
# so the helper still runs.
offhand_on() {
  local -a saves=("$wtf"/Account/*/SavedVariables/Offhand.lua(N))
  local -a readable
  local file
  for file in "${saves[@]}"; do
    [[ -r $file ]] && readable+=("$file")
  done
  (( ${#readable} == 0 )) && return 0
  for file in "${readable[@]}"; do
    grep -qs '^\["enabled"\] = false[[:space:]]*$' "$file" || return 0
  done
  return 1
}
# The app stays resident for its controls even when the shared preference is off.
span_enabled() {
  local enabled=$(defaults read com.scottlandes.wow-span WowSpanEnabled 2>/dev/null)
  [[ $enabled != 0 ]]
}

# --- The game's own settings ------------------------------------------------
#
# WowSpan changes two CVars in the game's Config.wtf. The user's values are kept in a backup
# next to that file, so they can be put back exactly as they were - including not being there
# at all.

# Rewrite the game's Config.wtf through a temporary file in the same directory, so a crash or a
# full disk can never leave the game with a half-written config. The file's mode is kept, every
# unrelated line is kept as it is, and duplicate keys are collapsed into one.
#
# mode: set (write a quoted value), line (write this exact line), remove (drop the key).
rewrite_cvar() {
  local key=$1 mode=$2 payload=$3
  local file="$wtf/Config.wtf"
  # A symlinked config is somebody else's setup: do not replace it.
  [[ -f $file && ! -L $file ]] || return 1
  # A config we do not understand is not ours to edit.
  local line malformed=0
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -z ${line//[[:space:]]/} || $line == '#'* ]] && continue
    [[ $line == [A-Za-z_][A-Za-z0-9_]*' '* ]] || { malformed=1; break; }
  done < "$file"
  (( malformed )) && return 1
  local bits=$(stat -f '%Lp' "$file") || return 1
  local tmp="$file.wowspan.$$"
  local replaced=0
  {
    while IFS= read -r line || [[ -n $line ]]; do
      case $line in
        ("SET $key"|"SET $key "*)
          [[ $mode == remove ]] && continue
          (( replaced )) && continue
          replaced=1
          if [[ $mode == line ]]; then print -r -- "$payload"; else print -r -- "SET $key \"$payload\""; fi
          ;;
        (*) print -r -- "$line";;
      esac
    done < "$file"
    if [[ $mode != remove ]] && (( ! replaced )); then
      if [[ $mode == line ]]; then print -r -- "$payload"; else print -r -- "SET $key \"$payload\""; fi
    fi
  } > "$tmp" || { rm -f "$tmp"; return 1; }
  chmod "$bits" "$tmp" 2>/dev/null
  mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}
# Write one CVar into the game's Config.wtf.
set_cvar() {
  local key=$1 value=$2
  rewrite_cvar "$key" set "$value"
}
# The value the game has for a CVar right now, as "SET key \"value\"".
cvar_current() {
  local key=$1 file="$wtf/Config.wtf"
  [[ -f $file ]] || return 1
  local line value
  while IFS= read -r line || [[ -n $line ]]; do
    case $line in
      ("SET $key"|"SET $key "*) ;;
      (*) continue;;
    esac
    value=${line#"SET $key"}
    value=${value#"${value%%[![:space:]]*}"}
    value=${value#\"}
    value=${value%\"}
    print -r -- "SET $key \"$value\""
    return 0
  done < "$file"
  return 1
}
# Remember the game's own settings before the first change, so they can be put back exactly.
backup_cvars() {
  local file="$wtf/Config.wtf" backup="$wtf/Config.wtf.wowspan-backup"
  [[ -f $file && ! -L $file ]] || return 1
  [[ -f $backup ]] && return 0
  local tmp="$backup.wowspan.$$" key line
  {
    print -r -- '# wow-span: the game settings as they were before WowSpan changed them'
    for key in GxWindowedResolution HardwareCursor; do
      local found=0
      while IFS= read -r line || [[ -n $line ]]; do
        case $line in
          ("SET $key"|"SET $key "*) ;;
          (*) continue;;
        esac
        (( found )) && continue
        print -r -- "$line"
        found=1
      done < "$file"
      (( found )) || print -r -- "# $key absent"
    done
  } > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$backup" || { rm -f "$tmp"; return 1; }
}
# The original line for a CVar, if the game had one.
backup_line() {
  local key=$1 backup="$wtf/Config.wtf.wowspan-backup"
  [[ -f $backup ]] || return 1
  local line
  while IFS= read -r line || [[ -n $line ]]; do
    case $line in
      ("SET $key"|"SET $key "*) ;;
      (*) continue;;
    esac
    print -r -- "$line"
    return 0
  done < "$backup"
  return 1
}
# What the watcher last wrote, so a value the user changed by hand is left alone.
state_line() {
  local key=$1 state="$wtf/Config.wtf.wowspan-state"
  [[ -f $state ]] || return 1
  local line
  while IFS= read -r line || [[ -n $line ]]; do
    case $line in
      ("SET $key"|"SET $key "*) ;;
      (*) continue;;
    esac
    print -r -- "$line"
    return 0
  done < "$state"
  return 1
}
remember_written() {
  local key=$1 value=$2 state="$wtf/Config.wtf.wowspan-state"
  local tmp="$state.wowspan.$$" line
  {
    if [[ -f $state ]]; then
      while IFS= read -r line || [[ -n $line ]]; do
        case $line in
          ("SET $key"|"SET $key "*) continue;;
        esac
        print -r -- "$line"
      done < "$state"
    fi
    print -r -- "SET $key \"$value\""
  } > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$state" || { rm -f "$tmp"; return 1; }
}
forget_written() {
  local key=$1 state="$wtf/Config.wtf.wowspan-state"
  [[ -f $state ]] || return 0
  local tmp="$state.wowspan.$$" line
  {
    while IFS= read -r line || [[ -n $line ]]; do
      case $line in
        ("SET $key"|"SET $key "*) continue;;
      esac
      print -r -- "$line"
    done < "$state"
  } > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$state" || { rm -f "$tmp"; return 1; }
}
# Put the game's own settings back - but only where the watcher is the one that changed them.
restore_cvars() {
  local file="$wtf/Config.wtf"
  [[ -f $file && ! -L $file ]] || return 1
  [[ -f "$wtf/Config.wtf.wowspan-backup" ]] || return 1
  local key wrote current original
  for key in GxWindowedResolution HardwareCursor; do
    wrote=$(state_line "$key") || continue
    current=$(cvar_current "$key") || continue
    # The user changed the value by hand: leave it alone.
    [[ $current == "$wrote" ]] || continue
    if original=$(backup_line "$key"); then
      rewrite_cvar "$key" line "$original" || continue
    else
      rewrite_cvar "$key" remove "" || continue
    fi
    forget_written "$key"
  done
}
# HardwareCursor 1: the game does not draw a cursor into its frame. WowSpan draws the arrow on the
# physical screens at the live pointer position instead, so clicking is not a frame behind.
#
# The game reads its settings at launch, so this never writes while the game is running.
pin_window() {
  local helper_id=$1 canvas_id size
  # Never edit the game's settings while the game is running.
  [[ -n $(wow_pid) ]] && return 0
  if ! offhand_on || ! span_enabled; then
    # Offhand is off, or the helper is off: the game keeps its own window and its own cursor.
    restore_cvars
    return 0
  fi
  # Accept only a ready canvas published by this running helper, not a size from an old log.
  if [[ -z $helper_id || ! -r "$dir/.wow-span-canvas" ]]; then return 0; fi
  read -r canvas_id size < "$dir/.wow-span-canvas" || return 0
  if [[ $canvas_id != "$helper_id" || $size != <1->x<1-> ]]; then return 0; fi
  # Remember the game's own settings before the first change, so they can be put back exactly.
  backup_cvars || return 0
  set_cvar HardwareCursor 1 && remember_written HardwareCursor 1
  set_cvar GxWindowedResolution "$size" && remember_written GxWindowedResolution "$size"
  return 0
}

# --- Finding the game -------------------------------------------------------
#
# The game directory does not change between runs, and we need it BEFORE WoW starts: the canvas
# has to exist when the client launches, or the client opens on the wrong display.
wtf=""
game_dir=""
auto_game_dir=""
attempted=0
last_wow_pid=""
retry_at=0
log="$dir/run.log"
# A game install is the client bundle, or at least the folder the game writes its settings
# into. Anything else is somebody else's folder.
game_install_valid() {
  local root=${1%/}
  [[ -d $root/WTF/Account ]] || return 1
  [[ -d "$root/World of Warcraft.app" || -f $root/WTF/Config.wtf ]]
}
# The WTF folder sits next to the client bundle: <root>/World of Warcraft.app and <root>/WTF.
# Ask Spotlight first so any install location works, then cover the usual places.
game_roots() {
  local -a roots
  local app
  # Read line by line: an install path can contain spaces.
  while IFS= read -r app; do
    [[ -n $app ]] && roots+=("${app:h}")
  done < <(mdfind "kMDItemFSName == 'World of Warcraft.app'" 2>/dev/null | head -10)
  # A folder that is not there must not turn into a candidate: without this the glob hands the
  # literal pattern to the caller.
  setopt localoptions nullglob
  for app in "$HOME"/Games/World\ of\ Warcraft/*/World\ of\ Warcraft.app \
             /Applications/World\ of\ Warcraft/*/World\ of\ Warcraft.app \
             /Applications/World\ of\ Warcraft.app \
             "$HOME"/Applications/World\ of\ Warcraft.app; do
    [[ -e $app ]] && roots+=("${app:h}")
  done
  if (( ${#roots} )); then
    print -rl -- "${roots[@]}"
  fi
  return 0
}
# Find the install to use.
#
# More than one candidate is not a guess: the user picks one in WowSpan Control, and until then
# the watcher waits instead of pointing the canvas at the wrong game.
discover_game_dir() {
  local -a valid
  local root known duplicate
  for root in "${(@f)$(game_roots)}"; do
    [[ -n $root ]] || continue
    root=${root%/}
    game_install_valid "$root" || continue
    duplicate=0
    for known in "${valid[@]}"; do
      if [[ $known == $root ]]; then duplicate=1; break; fi
    done
    (( duplicate )) && continue
    valid+=("$root")
  done
  if (( ${#valid} == 1 )); then
    auto_game_dir=$valid[1]
    game_dir=$auto_game_dir
    wtf="$game_dir/WTF"
    return 0
  fi
  auto_game_dir=""
  game_dir=""
  wtf=""
  return 1
}
resolve_game_dir() {
  local pid=$1
  # The running client wins: it is where the game actually is.
  if [[ -n $pid ]]; then
    local from_pid
    from_pid=$(ps -o command= -p $pid 2>/dev/null | sed -E 's|^(.*)/World of Warcraft\.app/.*|\1|')
    if [[ -n $from_pid && -d $from_pid/WTF ]]; then
      game_dir=$from_pid
      wtf="$game_dir/WTF"
      return 0
    fi
  fi
  # The folder the user picked in WowSpan Control wins over anything we find ourselves.
  if [[ -r "$dir/.wow-span-gamedir" ]]; then
    local chosen
    chosen=$(head -1 "$dir/.wow-span-gamedir" | tr -d '\r')
    if [[ -n $chosen ]] && game_install_valid "$chosen"; then
      game_dir=$chosen
      wtf="$game_dir/WTF"
      return 0
    fi
  fi
  # The install we found last time, as long as it is still there.
  if [[ -n $auto_game_dir ]] && game_install_valid "$auto_game_dir"; then
    game_dir=$auto_game_dir
    wtf="$game_dir/WTF"
    return 0
  fi
  # A fresh look.
  discover_game_dir
}

while true; do
  pid=$(wow_pid)
  if [[ -n $pid && $pid != $last_wow_pid ]]; then
    attempted=0
  fi
  last_wow_pid=$pid
  now=$EPOCHSECONDS

  if resolve_game_dir "$pid"; then
    if offhand_on; then
      helper_id=$(helper_pid)
      if [[ -n $helper_id ]]; then
        attempted=1
        if [[ -z $pid && -f $wtf/Config.wtf ]]; then pin_window "$helper_id"; fi
      elif (( ! attempted )) || (( now >= retry_at )); then
        # The helper failed. Try again, but slowly: the helper never asks for a permission by
        # itself, so a slow retry cannot turn into a dialog loop - and it means granting the
        # permission in System Settings is enough to get it running, with no manual restart.
        attempted=1
        retry_at=$(( now + 60 ))
        # LaunchServices starts a separate process; redirect its output, not just open's.
        # 1x, not 2x: the mirror is what the eye judges, and 1x captures a quarter of the pixels,
        # which keeps the pointer responsive. Add --retina for a sharper picture on a 4K panel.
        open -g -a "$dir/WowSpan.app" --stdout "$log" --stderr "$log" --args >> "$log" 2>&1
      fi
    else
      # Offhand is off: remove the canvas and give the game its own window back.
      if [[ -n $(helper_pid) ]]; then
        pkill -f 'WowSpan\.app/Contents/MacOS/wow-span' 2>/dev/null || true
      fi
      attempted=0
      retry_at=0
      # The helper is gone, so it cannot draw the replacement arrow. The game reads its settings
      # at launch, so the game's own settings are put back now - but only while it is not running.
      if [[ -z $pid && -f $wtf/Config.wtf ]]; then pin_window ""; fi
    fi
  fi
  sleep 2
done
