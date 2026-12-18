# exowm

A personal scrolling window manager for macOS. Windows live on an endless strip of columns, each holding 1–3 windows. [DESIGN.md](DESIGN.md) has the full design.

**Status: 1.8.2.** exowm lays out windows as a scrolling strip of columns, each holding 1–3 windows, on nine workspaces shared out between your displays. Windows glide into place on springs, and a ring marks the focused window.

| Key | Action |
|---|---|
| ⌥← / ⌥→ | Focus the column to the left / right (wraps around) |
| ⌥↑ / ⌥↓ | Focus up / down within the column |
| ⌥[ / ⌥] | Stack the window into the column to the left / right |
| ⌥⇧[ / ⌥⇧] | Pop the window out of its stack, to the left / right |
| ⌥⇧← / ⌥⇧→ | Stack a lone window, or pop a stacked one |
| ⌥⇧↑ / ⌥⇧↓ | Move the window up / down within its stack |
| ⌃⌥⇧← / ⌃⌥⇧→ | Move the column left / right |
| ⌥. / ⌥, | Next / previous width: 1/3, 1/2, 2/3 |
| ⌥= / ⌥- | Column width ±10 % |
| ⌥⇧F | Toggle full width |
| ⌥T | Float the window, or tile it |
| ⌥F | The workspace's floating windows to the front; from one of them, tucked away (again to bring them back) |
| ⌃⌥B | Rebalance: new widths for every workspace's columns, comfortable on each display (again to undo) |
| ⌃⌥F | Every column on this display full width, or each at its own width again (remembered per display) |
| ⌥C | Centre the column on screen; again to scroll back |
| ⌥V | Present the window alone in the middle; again to put everything back |
| ⌥⇧= / ⌥⇧- | Window taller / shorter |
| ⌃⌥R / ⌥⇧B | Reset the window's height / even out the column |
| ⌥1 … ⌥9 | Show workspace 1–9 |
| ⌥⇧1 … ⌥⇧9 | Send the window to workspace 1–9, and follow it (`[workspaces] follow = false` to stay) |
| ⌃⌥Tab | Back to the previous workspace |
| ⌥⌘→ | Next workspace |
| ⌥D | Focus the next display |
| ⌥⇧D | Send the window to the next display, and follow it |
| ⌥W | Workspace switcher: hold ⌥, tap W to move on (⇧W back), let go to switch |
| ⌥Tab | Column switcher: hold ⌥, tap Tab to move along the strip, then the floating windows (⇧Tab back), let go to go there |

On a keyboard layout where ⌥ types characters (German, French, Nordic…: ⌥L is @ on a German Mac keyboard), choose ⌃⌥ under **Modifier for the default keys** in Settings → Keys, or set `modifier = "ctrl+opt"` under `[keys]`: every default key then uses ⌃⌥ instead of ⌥, and keys you've set yourself stay as they are.

A column holds at most 3 windows; stacking into a full one makes the focus ring blink. Scrolling, moving, stacking and resizing glide, in about a third of a second; switching workspaces is instant. `[animation]` in the config tunes the springs or turns them off, and so does macOS's Reduce Motion setting. `[border]` sets the ring's width and colour, or turns it off. The menu-bar item shows the current workspace (a label from the config, or its number) and switches workspaces from its menu; focusing a window on another workspace, by clicking it or with ⌘-Tab, switches there. With several displays, each has its own workspaces, shared out left to right (with two, 1–4 on the left and 5–9 on the right), and shows one of them: ⌥1–9 shows a workspace on its own display and takes you there. The menu-bar item then shows every display's workspace, left to right.

Everything, keys and rules included, can be changed in **Settings…** (⌘, in the menu), or in `~/.config/exowm-dev/config.toml` (**Open Config File**), which the settings window reads and writes, so it can be shared and kept under version control. Changes apply as soon as they're made or saved, and exowm writes a starter file listing every setting and command the first time it runs. The layout survives exowm restarts, and windows find their places again after being minimized, hidden, in full screen, or after their app restarts, reboots included. **Pause** in the menu-bar item moves every window back on screen and stops managing them; **Quit** does the same before exiting. exowm also pauses by itself while another tiling window manager (OmniWM, AeroSpace, Amethyst, yabai) runs.

## Requirements

- Apple Silicon Mac, macOS 26 or later
- Xcode with Swift 6.2 or later

## Build and run

```sh
make run     # build, bundle "exowm Dev.app", sign it, install it in ~/Applications and launch it
make test    # run the ExoCore unit tests
make logs    # stream exowm's log
make release # build an optimized, signed "exowm.app" and zip it for another Mac
make icon    # redraw Resources/AppIcon.icns from Scripts/icon.swift
```

On first launch, macOS asks for Accessibility access: turn on **exowm Dev** in System Settings → Privacy & Security → Accessibility. The permission survives rebuilds because `make run` signs the app with your Apple Development certificate. Set `EXOWM_SIGNING_IDENTITY` to use another identity.

The menu-bar item shows the permission status, how many windows exowm manages, and any other window managers that are running. **List Windows** writes the full list to `~/.local/state/exowm-dev/windows.txt`, with each window's bundle ID and Accessibility role and subrole (for rules), and what exowm would do with it. `pkill -USR1 -f exowm` writes it too.

If the permission ever looks granted but exowm says it isn't (for example after changing the signing identity), remove **exowm Dev** from the Accessibility list and add it again, or run `tccutil reset Accessibility com.jfboily.exowm.dev`.

## Install for daily use

`make release` builds an optimized **exowm.app** (bundle ID `com.jfboily.exowm`), signs it with your Apple Development certificate and zips it as `build/exowm-<version>.zip`. It's separate from exowm Dev: its own settings in `~/.config/exowm/`, its own saved layout and its own Accessibility entry. Don't run both on one Mac; they would fight over the windows.

On the other Mac (Apple Silicon, macOS 26 or later; no Xcode needed):

1. Copy the zip over (AirDrop, iCloud Drive, a USB stick…), unzip it, and move **exowm.app** to `/Applications`.
2. The app is signed but not notarized, so macOS blocks the first launch of a copy that came through AirDrop, Mail or a browser. Either clear the download flag in Terminal (`xattr -dr com.apple.quarantine /Applications/exowm.app`), or open it once, then choose **Open Anyway** in System Settings → Privacy & Security.
3. Turn on **exowm** in System Settings → Privacy & Security → Accessibility.
4. To start it at login, choose **Open at Login** in its menu.
5. Quit OmniWM or any other tiling window manager, and remove it from your login items: exowm pauses while one runs.

The first launch writes `~/.config/exowm/config.toml`. To bring your settings along, copy `~/.config/exowm-dev/config.toml` from this Mac there instead.

**Updating:** releases from GitHub update themselves: exowm checks for a new one once a day (turn that off with `[updates] check = false`, or in Settings → Updates) and whenever you choose **Check for Updates…** in its menu, and offers to install it, skip it, or wait. For a build of your own, run `make release` again, quit exowm from its menu (it puts every window back on screen), replace the app and open it. Builds signed with the same certificate keep the Accessibility permission. The version comes from `VERSION`; the build number counts commits, so it tells which commit a build came from.

**Logs:** `/usr/bin/log stream --level info --predicate 'subsystem == "com.jfboily.exowm"'`.

## Layout

| Path | What |
|---|---|
| `Sources/ExoCore` | Pure Swift: model, rules, layout, window motion. No AppKit, fully unit-tested. `SpringAnimation.swift` comes unchanged from OmniWM (see NOTICE). |
| `Sources/ExoMac` | macOS glue: Accessibility observers and frame writes (one queue per app), the display clock, the focus border, window focus, hotkeys, window-server levels and corner radii. `PrivateAPIs.swift` comes from OmniWM, its private functions now looked up at runtime (see NOTICE). |
| `Sources/exowm` | The menu-bar app and `WindowManager`, the controller that ties it together. |
| `Scripts/dev.sh` | Builds, bundles, signs, installs and launches the dev app. |
| `Scripts/release.sh` | Builds, bundles, signs and zips the release app (`make release`). |
| `Scripts/icon.swift` | Draws the app icon; `make icon` turns it into `Resources/AppIcon.icns`. |

## Licence

GPL-2.0-only. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
