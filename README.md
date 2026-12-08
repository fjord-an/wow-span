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

The watcher keeps the helper available while Offhand is on. WoW Span can be ready before the
game starts, but screen capture runs only while the game is in front and the mirror can be shown.

> Uses the private `CGVirtualDisplay` API (the same one DeskPad and BetterDisplay use), so a macOS
> update could break it. It never modifies or injects into the WoW client — it only captures the
> screen. Not affiliated with Blizzard or the Offhand author.

## Requirements

- macOS on Apple silicon (tested on macOS 27, M5 Pro) with two monitors
- Xcode or the Command Line Tools (`xcode-select --install`) only if you build from source
- Offhand installed in WoW

**You do not need BetterDisplay, DeskPad or any other virtual-display tool.** wow-span creates the
virtual display itself, by calling the same private `CGVirtualDisplay` API those apps wrap. It
also does its own mirroring, so there is nothing else to install or keep running.

## Install

**From a release build:**

1. Download `wow-span-<version>.zip` from the releases page and unzip it.
2. Right-click **Install WowSpan.command** and choose **Open**. macOS asks once, because the
   file came from the internet.
3. Turn on WowSpan under **Screen & System Audio Recording** and **Accessibility**. The
   installer opens both panes for you.
4. Launch WoW.

The installer clears the download mark macOS puts on files, installs the watcher, and asks macOS
for the two permissions, so there is nothing else to configure. The watcher sets WoW's windowed
resolution to the span size, so WoW has to start after the install, not before.

Every release has a `.sha256` file next to the archive. To check a download:

```sh
shasum -a 256 ~/Downloads/wow-span-2.6.2.zip
```

**From source:**

```sh
git clone https://github.com/fjord-an/wow-span.git ~/wow-span
~/wow-span/install.sh
```

Keep the extracted folder in one writable place, such as `~/wow-span`. The helper, the watcher
and the control app share state in that folder, so moving or deleting it while the game is
running breaks the setup.

The release archive already contains the signed apps, so `install.sh` needs neither Xcode nor
the Command Line Tools. Building from source does: run `xcode-select --install` first.

Then grant the two permissions (see [Permissions](#permissions) below) and launch WoW.

## Controls

Use **WoW Span** in the menu bar or open **WowSpan Control.app** from the install folder. Both
control the same **Enabled** setting. In the Control app, uncheck **Show in menu bar** if you
prefer to use only the window. Both choices survive a restart. If the mirror covers the menu bar
while you play, Cmd-Tab away from WoW to use the controls.

Turning **Enabled** off stops capture, hides the mirror and removes the **WoW Span** display.
The helper stays available so you can turn it on again. Re-enable it before launching WoW for a
spanned session; removing the display during play may move the game to a physical screen.
Quitting **WowSpan Control** does not turn the helper off. **Quit WowSpan** exits the helper, but
the watcher restarts it while Offhand is on.

### Choose and arrange displays

In **WowSpan Control**, choose a **Game display**, an **Offhand display**, and whether the game
goes on the left or right of the virtual canvas. The preview gives the canvas size and the seam
to enter in the Offhand wizard. **Apply Layout** saves the pair and rebuilds the canvas; quit WoW
before applying, then relaunch it. This doesn't rearrange your macOS desktop.

With exactly two active displays, WowSpan can pick them automatically. With additional displays,
select the two you want to use; the others stay on the desktop. If a saved display disconnects,
WowSpan waits for it to return or for you to choose a replacement.

### Point WowSpan at your game

WowSpan has to know where World of Warcraft is installed, because the canvas must exist before
the game launches. **WowSpan Control** shows the install it found, or says that it found none.
When it finds none, choose the folder with **Choose…**: pick the directory that holds
`World of Warcraft.app` and the `WTF` folder. The choice is saved and used from then on.
**Use Automatic** goes back to letting WowSpan look for the install itself. When more than one
install is found, WowSpan does not guess: it waits until you pick one in **WowSpan Control**.

If the picture is boxed in with large black bars, quit WoW completely and leave WowSpan enabled.
Run `install.sh` if the watcher isn't installed: opening `WowSpan.app` alone doesn't update WoW's
saved windowed resolution. The watcher uses the canvas size for your selected displays and
updates the setting only while WoW is closed. Then relaunch WoW in Windowed mode.

## Permissions

wow-span needs two macOS permissions:

| Permission | Why |
|---|---|
| **Screen & System Audio Recording** | It captures the virtual display to mirror it. |
| **Accessibility** | It moves the WoW window onto the canvas and keeps the pointer inside the game. |

Grant them in **System Settings → Privacy & Security**, adding `~/wow-span/WowSpan.app` to
**Screen & System Audio Recording** and to **Accessibility**.

### The setup window

If a permission is missing, the menu bar item shows a warning. Choose **Permissions…** in the
menu or in **WowSpan Control** to open the setup window and jump to the relevant settings pane.

The window shows the live status of each permission. With **Enabled** on, the canvas starts when
both grants are visible to the helper. If macOS asks to restart the app after granting Screen
Recording, do that first. Use **Reveal WowSpan.app in Finder** if the app is missing from the
Accessibility list; add **WowSpan.app**, not **WowSpan Control.app**.

**macOS only asks an app once per permission, and it remembers a refusal**, so there may be no
prompt to click: that is why the window exists, and why it points at the settings panes instead.
The helper checks permissions without prompting when the watcher starts it.

### "It was enabled, why does it say it is not?"

macOS keys a permission to the **code signature**, not to the file path. An ad-hoc signed build
gets a designated requirement of `cdhash H<hash of that exact binary>`, so **every rebuild is a
different app** as far as macOS is concerned: the old entry still shows as enabled, but the new
binary is rejected.

`build.sh` avoids this by signing with an explicit designated requirement of
`identifier "com.scottlandes.wow-span"`, which is identical in every build — so **the grant
survives rebuilds** and you only set it up once. `build.sh` prints the requirement it used:

```sh
codesign -d -r- ~/wow-span/WowSpan.app
# designated => identifier "com.scottlandes.wow-span"
```

If you build with a real certificate instead ("Apple Development" or "Developer ID Application"),
`build.sh` uses that, and the requirement identifies the signer instead of the name.

If a grant still does not apply — for example after changing the bundle identifier — remove the
stale `WowSpan.app` entry and re-add the current one:

1. **Screen & System Audio Recording** → select `WowSpan.app` → **–** → **+** → add
   `~/wow-span/WowSpan.app` again.
2. **Accessibility** → the same.

## Set up WoW and Offhand (once)

The **Game display** is shown at its configured desktop size; the **Offhand display** is scaled
to match its height. The helper's virtual display is called **WoW Span**.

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

**Lan Mouse:** the pointer hand-off can be blocked while WoW is in front and the pointer is
confined to the game area. Cmd-Tab out of WoW to hand off to the other machine.

## One helper, one canvas

Two helpers must never run at once: they fight over the same virtual display, and when the loser
exits it tears down the winner's canvas — taking the running game's display with it. The helper
holds an exclusive lock for its lifetime, so a second copy exits immediately instead.

## Troubleshooting

**Screens and windows**

- **Screens look wrong / stuck:** Cmd-Tab out of WoW to pause capture, or turn off **Enabled** to
  remove the virtual display.
- **Monitors left mirrored after a crash:** run `./unmirror`.
- **WoW opened on one screen:** it launched before the virtual display was ready — relaunch it.
- **WoW froze ~30 s after launch, every time:** WoW saved a window bigger than WoW Span, so it
  overlaps monitors with different scaling and keeps resizing itself. Quit WoW and leave WowSpan
  enabled until the watcher saves the correct resolution, then relaunch. The helper reserves
  room for the title bar separately, so it doesn't squeeze the game area. A window that doesn't
  fill the span gets black bars instead of being stretched.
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
  watcher sets the same value in `Config.wtf` while WoW is not running, and puts your own value
  back when the helper is off.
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
- The menu bar item shows **⚠ WoW Span** when the helper stopped on its own, and the tooltip
  says why. A canvas that keeps getting rebuilt stops the rebuilds instead of looping: toggle
  **Enabled** off and on, or change the display selection, to start it again.

## Uninstall

```sh
~/wow-span/uninstall.sh
```

## License

MIT — see [LICENSE](LICENSE).
