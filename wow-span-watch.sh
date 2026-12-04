#!/bin/zsh
# Run by the LaunchAgent (see install.sh).
#
# A healthy helper stays resident while Offhand is on so the canvas is ready before WoW launches.
#
# The canvas sits to the LEFT of every physical screen, so Lan Mouse's edge barrier (which sits
# at the union box's right edge) stays on the real right edge of the desktop.
#
# Offhand's account-wide on/off switch, as WoW last saved it, decides whether we run at all.
dir=${0:A:h}
zmodload zsh/datetime
# macOS truncates process names at 16 characters ("World of Warcraf"), so
# pgrep -x 'World of Warcraft' never matches. Match the full path instead.
wow_pid() { pgrep -f 'World of Warcraft\.app/Contents/MacOS/World of Warcraft' | head -1; }
helper_pid() { pgrep -f 'WowSpan\.app/Contents/MacOS/wow-span' | head -1; }
# Offhand's account-wide on/off switch, as WoW last saved it
offhand_on() {
  local -a saves=("$wtf"/Account/*/SavedVariables/Offhand.lua(N))
  (( ${#saves} == 0 )) || ! grep -qs '^\["enabled"\] = false' "${saves[@]}"
}
# The app stays resident for its controls even when the shared preference is off.
span_enabled() {
  local enabled=$(defaults read com.scottlandes.wow-span WowSpanEnabled 2>/dev/null)
  [[ $enabled != 0 ]]
}
normal_window=1920x1080   # WoW window size with Offhand off - set it to your game screen
set_cvar() {
  local key=$1 value=$2 file="$wtf/Config.wtf"
  if grep -q "^SET $key " "$file"; then
    grep -Fxq "SET $key \"$value\"" "$file" || sed -i '' "s/^SET $key .*/SET $key \"$value\"/" "$file"
  else
    printf 'SET %s "%s"\n' "$key" "$value" >> "$file"
  fi
}
# HardwareCursor 1: the game does not draw a cursor into its frame. WowSpan draws the arrow on the
# physical screens at the live pointer position instead, so clicking is not a frame behind.
pin_window() {
  local helper_id=$1 canvas_id size
  if ! offhand_on || ! span_enabled; then
    set_cvar GxWindowedResolution "$normal_window"
    # The helper draws its own arrow, so the game must stop drawing one too - but only while
    # the helper is mirroring. Restore the game's own cursor when it is not.
    set_cvar HardwareCursor 0
    return
  fi
  # Accept only a ready canvas published by this running helper, not a size from an old log.
  if [[ -z $helper_id || ! -r "$dir/.wow-span-canvas" ]]; then return 0; fi
  read -r canvas_id size < "$dir/.wow-span-canvas" || return 0
  if [[ $canvas_id != "$helper_id" || $size != <1->x<1-> ]]; then return 0; fi
  set_cvar HardwareCursor 1
  set_cvar GxWindowedResolution "$size"
  return 0
}

# The game directory does not change between runs, and we need it BEFORE WoW starts: the canvas
# has to exist when the client launches, or the client opens on the wrong display. So resolve it
# from the running client when there is one, and fall back to the installed location.
wtf=""
game_dir=""
attempted=0
last_wow_pid=""
retry_at=0
log="$dir/run.log"
resolve_game_dir() {
  local pid=$1
  # The folder the user picked in WowSpan Control wins: it is what they told us to use.
  if [[ -r "$dir/.wow-span-gamedir" ]]; then
    local chosen
    chosen=$(head -1 "$dir/.wow-span-gamedir" | tr -d '\r')
    if [[ -n $chosen ]] && game_install_valid "$chosen"; then
      game_dir=$chosen
      wtf="$chosen/WTF"
      return 0
    fi
  fi
  if [[ -n $pid ]]; then
    game_dir=$(ps -o command= -p $pid | sed -E 's|^(.*)/World of Warcraft\.app/.*|\1|')
  elif [[ -z $game_dir ]]; then
    # Pick the install that actually has a WTF/Account tree (several sibling dirs exist).
    # The client bundle can live anywhere: Battle.net installs to /Applications by default.
    local root
    for root in ${(f)"$(game_roots)"}; do
      if game_install_valid "${root%/}"; then game_dir=${root%/}; break; fi
    done
  fi
  [[ -n $game_dir && -d $game_dir/WTF ]] || return 1
  wtf="$game_dir/WTF"
}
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
  for app in "$HOME"/Games/World\ of\ Warcraft/*/World\ of\ Warcraft.app \
             /Applications/World\ of\ Warcraft.app \
             "$HOME"/Applications/World\ of\ Warcraft.app; do
    roots+=("${app:h}")
  done
  print -rl -- $roots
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
      # Offhand is off: remove the canvas and restore the normal window size.
      if [[ -n $(helper_pid) ]]; then
        pkill -f 'WowSpan\.app/Contents/MacOS/wow-span' 2>/dev/null || true
      fi
      # The helper is gone, so it cannot draw the replacement arrow. WoW reads HardwareCursor at
      # launch, so restore it now for the next start; the quit path restores it again afterwards.
      if [[ -n $pid || -f $wtf/Config.wtf ]]; then
        set_cvar HardwareCursor 0
        [[ -z $pid ]] && set_cvar GxWindowedResolution "$normal_window"
      fi
      attempted=0
      retry_at=0
      if [[ -z $pid && -f $wtf/Config.wtf ]]; then pin_window ""; fi
    fi
  fi
  sleep 2
done
