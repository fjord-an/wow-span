# wow-span

Play World of Warcraft across **two monitors on a Mac** — so the
[Offhand](https://www.curseforge.com/wow/addons/offhand) addon can put your map, bags and chat on
the second screen while the game stays on the first.

The Mac WoW client refuses to make its window bigger than one display, and macOS has no "span
displays" mode. wow-span works around both without touching the game:

1. It creates a **virtual display** as wide as your monitors combined (e.g. 2528×1080).
2. WoW runs on that display, so WoW and Offhand see one wide monitor.
3. It **mirrors** each slice of that display onto your real monitors in real time, hiding WoW's
   title bar, drawing the cursor locally so it tracks your pointer, and stepping aside for Cmd-Tab
   and Mission Control.

It starts automatically when WoW launches (including from Battle.net) and stops when WoW quits.

> Uses the private `CGVirtualDisplay` API (the same one DeskPad and BetterDisplay use), so a macOS
> update could break it. It never modifies or injects into the WoW client — it only captures the
> screen. Not affiliated with Blizzard or the Offhand author.

## Requirements

- macOS on Apple silicon (tested on macOS 27, M5 Pro) with two monitors
- Xcode or the Command Line Tools (`xcode-select --install`) for `swiftc`
- Offhand installed in WoW

## Install

```sh
git clone https://github.com/fjord-an/wow-span.git ~/wow-span
~/wow-span/install.sh
```

Or download a release build, unzip it, and run `install.sh` from inside it.

Then grant the two permissions (see [Permissions](#permissions) below) and launch WoW.

## Permissions

wow-span needs two macOS permissions:

| Permission | Why |
|---|---|
| **Screen & System Audio Recording** | It captures the virtual display to mirror it. |
| **Accessibility** | It moves the WoW window onto the canvas and keeps the pointer inside the game. |

Grant them in **System Settings → Privacy & Security**, adding `~/wow-span/WowSpan.app` to
**Screen & System Audio Recording** and to **Accessibility**.

**The helper never asks for them.** macOS re-shows a permission dialog every time an untrusted app
requests one, and the LaunchAgent restarts the helper whenever it exits — so a prompt inside the
helper becomes a dialog loop you cannot escape. Instead the helper only *checks*, and if something
is missing it writes one line to `run.log` and exits:

```
wow-span: macOS did not authorize this build for Screen & System Audio Recording.
```

The watcher then keeps polling but does **not** relaunch the helper until the next WoW session, so
there is no loop. After you fix the permission, retry without waiting for a restart:

```sh
launchctl kickstart -k "gui/$(id -u)/com.scottlandes.wow-span"
```

### "It was enabled, why does it say it is not?"

macOS keys a permission to the **code signature**, not to the file path. An ad-hoc signed build
gets a designated requirement of `cdhash H<hash of that exact binary>`, so **every rebuild is a
different app** as far as macOS is concerned: the old entry still shows as enabled, but the new
binary is rejected.

After rebuilding, remove the stale `WowSpan.app` entry and re-add the current one:

1. **Screen & System Audio Recording** → select `WowSpan.app` → **–** → **+** → add
   `~/wow-span/WowSpan.app` again.
2. **Accessibility** → the same.

Two ways to avoid this entirely:

- **Use the same signing identity for every build.** `build.sh` uses an "Apple Development" or
  "Developer ID Application" certificate if one is installed, and the grant then survives rebuilds.
- **Pin the designated requirement to the bundle identifier.** An ad-hoc signature with an explicit
  requirement of `identifier "com.scottlandes.wow-span"` is identical in every build, so the grant
  keeps applying. It identifies the app by name rather than by signer, so use it only if you are
  comfortable with that on your machine. `build.sh` prints the requirement it used:

  ```sh
  codesign -d -r- ~/wow-span/WowSpan.app
  # designated => identifier "com.scottlandes.wow-span"
  ```

## Set up WoW and Offhand (once)

Your monitors are laid out left→right in the order of System Settings → Displays. The biggest
monitor is shown 1:1 and should be your game screen (Offhand's "Mainhand"); the others are scaled
to its height. The helper's virtual display is called **WoW Span**.

1. In WoW: **Options → Graphics → Monitor: WoW Span**, **Display Mode: Windowed**.
   (Offhand requires Windowed; wow-span hides the title bar for you.)
2. Quit and relaunch WoW so it picks up the new monitor size.
3. Run `/offhand wizard`, choose the manual setup, and set:
   - **Mainhand**: the side your game screen is on
   - **Seam**: game-screen width ÷ total width. Total width = sum over monitors of
     `width × gameScreenHeight ÷ height`. Example: 1920×1080 + portrait 900×1600 →
     1920 + 608 = 2528, seam = 1920 ÷ 2528 = **75.9%**.
4. Finish with **Create Mainhand HUD Layout** and reload.

**If you change your monitors** (rotate one, change resolution, rearrange), the virtual display
changes size: quit WoW, relaunch, and run the Offhand wizard again.

## Options

- **Offhand off = normal screen:** turn Offhand off (`/offhand toggle`), then quit WoW. Next launch
  wow-span stays off and WoW opens on your main monitor at `normal_window` (set in
  `wow-span-watch.sh`). Turn Offhand back on and relaunch to span again.
- The LaunchAgent runs `WowSpan.app` at **1×**: a quarter of the pixels of the 2× mode, which keeps
  the pointer responsive. Add `--retina` in `wow-span-watch.sh` for a sharper picture on a 4K panel.
- **The cursor is drawn locally.** WoW is set to `HardwareCursor 1`, so the game does not bake a
  cursor into its frame; wow-span draws the system arrow on the physical screens at your live
  pointer position. A cursor that travels with the game frame is one frame behind, which makes
  clicking bags and targets feel imprecise. `cursorHeightInCanvasPoints` in `main.swift` sets its
  size.
- `refreshRate` at the top of `main.swift` (default 60).
- Run it by hand instead of the LaunchAgent: `open -a ./WowSpan.app --args`.

## Where the canvas sits, and why

The canvas is placed to the **left** of every physical screen, not to the right.

This is a compatibility tweak for **LAN mouse-sharing tools** — programs that let one mouse and
keyboard control several computers over the network, like [Lan Mouse](https://lanmouse.app/),
Barrier, Deskflow or Synergy. They show a thin barrier at the edge of your desktop: push the
pointer into it and the cursor continues on the other machine.

Those tools size the barrier from one box around *all* your displays, including any virtual one.
With the canvas on the right, that box's right edge sits off the physical desktop, so the
hand-off silently stops working. With the canvas on the left, the barrier stays on the real right
edge of your screens, where it belongs.

If you do not use such a tool, the side the canvas sits on makes no difference to you.

**Known issue:** Lan Mouse does not work on this machine at the moment, whatever window is in
front — so this is not a wow-span placement problem. Whether the virtual canvas is involved is
not known yet. Left alone for now.

## One helper, one canvas

Two helpers must never run at once: they fight over the same virtual display, and when the loser
exits it tears down the winner's canvas — taking the running game's display with it. The helper
holds an exclusive lock for its lifetime, so a second copy exits immediately instead.

## Troubleshooting

**Screens and windows**

- **Screens look wrong / stuck:** Cmd-Tab out of WoW, or quit WoW (wow-span stops with it).
- **Monitors left mirrored after a crash:** run `./unmirror`.
- **WoW opened on one screen:** it launched before the virtual display was ready — relaunch it.
- **WoW froze ~30 s after launch, every time:** WoW saved a window bigger than WoW Span, so it
  overlaps monitors with different scaling and keeps resizing itself. Quit WoW, then in
  `WTF/Config.wtf` set `GxWindowedResolution` to the span size, e.g.
  `SET GxWindowedResolution "2528x1080"`.
- **The game is in the wrong place on the canvas, or part of it is cut off:** the helper mirrors the
  game area and the window may not fill the canvas. Check `run.log` for a line about WoW not
  accepting full-span placement, and confirm the window is on **WoW Span** in WoW's Graphics
  options.
- **The picture froze:** the helper now detects a stalled capture and releases the virtual display
  instead of leaving a frozen frame on screen. `run.log` says `capture stalled` or
  `capture stopped`; restart the watcher after fixing it.

**The mouse**

- **The cursor is missing, or macOS's arrow and the game's arrow both show:** wow-span draws its
  own arrow and keeps the game from drawing one. Run `/console HardwareCursor 1` in WoW. The
  watcher sets the same value in `Config.wtf` whenever WoW quits.
- **The drawn cursor is in the wrong place:** it is drawn at the live pointer position, but the
  game area and the pointer must be in the same coordinate space. If the arrow is mirrored
  vertically, you are running an older build — update and rebuild.
- **The pointer will not leave the game / the window keeps moving:** the pointer is deliberately
  held inside the game area so it cannot stray onto the hidden canvas. Cmd-Tab away to get your
  normal desktop back.

**Permissions** — see [Permissions](#permissions) above.

**Everything else**

- Log: `run.log` in this folder.
- The watcher logs a failed helper and backs off instead of retrying in a loop. If the helper
  cannot start, fix the cause and run
  `launchctl kickstart -k "gui/$(id -u)/com.scottlandes.wow-span"`.

## Uninstall

```sh
~/wow-span/uninstall.sh
```

## License

MIT — see [LICENSE](LICENSE).
