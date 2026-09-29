# exowm

A personal scrolling window manager for macOS. Windows live on an endless strip of columns, each holding 1–3 windows. [DESIGN.md](DESIGN.md) has the full design.

**Status: milestone M1 (the strip).** exowm lays out the windows of the main display as a scrolling strip of columns, one window per column. Stacks come in M2.

| Key | Action |
|---|---|
| ⌥← / ⌥→ | Focus the column to the left / right (wraps around) |
| ⌃⌥⇧← / ⌃⌥⇧→ | Move the column left / right |
| ⌥. / ⌥, | Next / previous width: 1/3, 1/2, 2/3 |
| ⌥⇧F | Toggle full width |

Keys are built in until the config file arrives (M3). **Pause** in the menu-bar item moves every window back on screen and stops managing them; **Quit** does the same before exiting. exowm also pauses by itself while another tiling window manager (OmniWM, AeroSpace, Amethyst, yabai) runs.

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

The menu-bar item shows the permission status, how many windows exowm manages, and any other window managers that are running. **List Windows** writes the full list, with what exowm would do with each window, to `~/.local/state/exowm-dev/windows.txt`.

If the permission ever looks granted but exowm says it isn't (for example after changing the signing identity), remove **exowm Dev** from the Accessibility list and add it again, or run `tccutil reset Accessibility com.jfboily.exowm.dev`.

## Layout

| Path | What |
|---|---|
| `Sources/ExoCore` | Pure Swift: model, rules, layout. No AppKit, fully unit-tested. |
| `Sources/ExoMac` | macOS glue: Accessibility observers and frame writes (one queue per app), window focus, hotkeys, window-server levels. `PrivateAPIs.swift` comes unchanged from OmniWM (see NOTICE). |
| `Sources/exowm` | The menu-bar app and `WindowManager`, the controller that ties it together. |
| `Scripts/dev.sh` | Builds, bundles, signs, installs and launches the dev app. |

## Licence

GPL-2.0-only. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
