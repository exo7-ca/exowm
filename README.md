# exowm

A personal scrolling window manager for macOS. Windows live on an endless strip of columns, each holding 1–3 windows. [DESIGN.md](DESIGN.md) has the full design.

**Status: milestone M6 (focus border).** exowm lays out the windows of the main display as a scrolling strip of columns, each holding 1–3 windows, on nine workspaces. Windows glide into place on springs, and a ring marks the focused window.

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
| ⌥⇧= / ⌥⇧- | Window taller / shorter |
| ⌃⌥R / ⌥⇧B | Reset the window's height / even out the column |
| ⌥1 … ⌥9 | Show workspace 1–9 |
| ⌥⇧1 … ⌥⇧9 | Send the window to workspace 1–9 |
| ⌃⌥Tab | Back to the previous workspace |
| ⌥⌘→ | Next workspace |

A column holds at most 3 windows; stacking into a full one makes the focus ring blink. Scrolling, moving, stacking and resizing glide, in about a third of a second; switching workspaces is instant. `[animation]` in the config tunes the springs or turns them off, and so does macOS's Reduce Motion setting. `[border]` sets the ring's width and colour, or turns it off. The menu-bar item shows the current workspace (a label from the config, or its number) and switches workspaces from its menu; focusing a window on another workspace, by clicking it or with ⌘-Tab, switches there.

Everything, keys included, can be changed in `~/.config/exowm-dev/config.toml` (**Open Config…** in the menu); changes apply on save, and exowm writes a starter file listing every setting and command the first time it runs. The layout survives exowm restarts. **Pause** in the menu-bar item moves every window back on screen and stops managing them; **Quit** does the same before exiting. exowm also pauses by itself while another tiling window manager (OmniWM, AeroSpace, Amethyst, yabai) runs.

## Requirements

- Apple Silicon Mac, macOS 26 or later
- Xcode with Swift 6.2 or later

## Build and run

```sh
make run     # build, bundle "exowm Dev.app", sign it, install it in ~/Applications and launch it
make test    # run the ExoCore unit tests
make logs    # stream exowm's log
```

On first launch, macOS asks for Accessibility access: turn on **exowm Dev** in System Settings → Privacy & Security → Accessibility. The permission survives rebuilds because `make run` signs the app with your Apple Development certificate. Set `EXOWM_SIGNING_IDENTITY` to use another identity.

The menu-bar item shows the permission status, how many windows exowm manages, and any other window managers that are running. **List Windows** writes the full list to `~/.local/state/exowm-dev/windows.txt`, with each window's bundle ID (for rules) and what exowm would do with it.

If the permission ever looks granted but exowm says it isn't (for example after changing the signing identity), remove **exowm Dev** from the Accessibility list and add it again, or run `tccutil reset Accessibility com.jfboily.exowm.dev`.

## Layout

| Path | What |
|---|---|
| `Sources/ExoCore` | Pure Swift: model, rules, layout, window motion. No AppKit, fully unit-tested. `SpringAnimation.swift` comes unchanged from OmniWM (see NOTICE). |
| `Sources/ExoMac` | macOS glue: Accessibility observers and frame writes (one queue per app), the display clock, the focus border, window focus, hotkeys, window-server levels and corner radii. `PrivateAPIs.swift` comes unchanged from OmniWM (see NOTICE). |
| `Sources/exowm` | The menu-bar app and `WindowManager`, the controller that ties it together. |
| `Scripts/dev.sh` | Builds, bundles, signs, installs and launches the dev app. |

## Licence

GPL-2.0-only. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
