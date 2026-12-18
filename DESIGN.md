# exowm — Design

> **Version:** 1.9 · how exowm works, and why. [README.md](README.md) covers using it.
> **Licence:** GPL-2.0-only (§12)

---

## 1. What exowm is

exowm is a window manager for macOS. It lays windows out on an endless horizontal **strip of columns**: the scrolling model of niri and PaperWM, as popularised on macOS by ChainYourMac. Each column holds 1–3 windows. A window can be stacked into a neighbouring column or popped out into a new one. Opening a window never shrinks the others; the strip scrolls to keep the focused window in view, and a strip wider than the screen is a ring.

**What it does:**

- A scrolling strip of columns of 1–3 windows: stack, pop, reorder, resize, centre, present one window alone.
- Nine virtual workspaces with instant switching, shared out between the displays.
- Several displays at once, in any arrangement, with nothing to configure.
- Spring animations, a focus border, switchers for workspaces and for columns.
- A TOML config that applies on save, and a settings window that edits it.
- Keyboard first; clicking a window focuses it, and exowm follows.
- Never stranding a window off screen: Quit and Pause put every window back, and a crash is restarted (§3.9).

**What it doesn't do, by design:**

- Any layout other than the strip (no BSP, no grid).
- Native macOS Spaces: exowm manages the current Space of each display and leaves the others alone.
- Anything that needs System Integrity Protection off, like pinning other apps' windows above the rest.
- Intel Macs, macOS before 26, the App Store (§6.4).

What isn't built yet is in §11.

### 1.1 Decisions

| # | Topic | Decision | Why |
|---|---|---|---|
| D1 | Licence | GPL-2.0-only | Allows reusing code from OmniWM, which is GPL-2.0-only (§8) |
| D2 | Stack | Swift 6, SwiftPM, macOS 26+, Apple Silicon | Direct access to AppKit, Accessibility and the window server |
| D3 | Layout | The scrolling strip only | Keeps the core small |
| D4 | Workspaces | Virtual, managed by exowm | Instant switching, and moving windows between workspaces, with SIP on |
| D5 | Config | A TOML file with live reload, and a settings window that writes it | Easy to share and version; easy to change |
| D7 | Column size | 1–3 windows | The core idea |
| D8 | Reuse | exowm's own model, layout and Accessibility layer; standalone files copied from OmniWM | OmniWM's engine is tied into its event pipeline |
| D9 | Displays | Several at once, in any arrangement (§3.11) | Laptops are used open beside a monitor as well as docked |
| D11 | Minimum sizes | Minimum widths are learned: a column is never narrower than its windows | Apps that refuse a narrow width would otherwise overlap their neighbours |
| D12 | Workspaces and displays | Each display has its own range of workspaces (§3.11) | An app given its own workspace always comes back on the same display |

(D6 and D10 were planning decisions, since retired; the numbers stay so references keep working.)

---

## 2. Vocabulary

| Term | Meaning |
|---|---|
| Display | A screen exowm manages: the built-in one, or an external monitor. |
| Workspace | One of nine sets of windows, "1"–"9". Each display shows one of its own at a time; hidden workspaces keep their layout. |
| Strip | A workspace's ordered row of columns. Wider than the screen, it's a ring (§3.4). |
| Column | One slot in the strip: 1–3 windows sharing one width. |
| Stack | A column with 2–3 windows, split vertically. |
| Viewport | The part of the strip a display shows, set by the workspace's scroll offset. |
| Parked | Moved off screen, leaving a 1-pt sliver at an edge: windows outside the viewport, and every window of a hidden workspace. macOS doesn't allow windows fully off screen. |
| Tiled | Placed in the strip by exowm. |
| Floating | Belongs to a workspace, but exowm doesn't place it: dialogs, panels, windows a rule or ⌥T floats. |
| Rule | A config entry that matches windows by app, title or role, and sets floating, workspace or width. |
| Focused display | The display holding the focused window; keys act on its workspace. |

---

## 3. The model

### 3.1 Picture

```
             ┌─────── viewport = display working area ────────┐
   ┌──────┐  │ ┌────────┐ ┌──────────────────────┐ ┌────────┐ │  ┌──────────┐
   │  A1  │  │ │   B1   │ │                      │ │   D1   │ │  │    E1    │
   │      │  │ ├────────┤ │          C1          │ ├────────┤ │  │          │
   │      │  │ │   B2   │ │                      │ │   D2   │ │  │          │
   │      │  │ │        │ │                      │ ├────────┤ │  │          │
   │      │  │ │        │ │                      │ │   D3   │ │  │          │
   └──────┘  │ └────────┘ └──────────────────────┘ └────────┘ │  └──────────┘
             └────────────────────────────────────────────────┘
```

Columns A–E form the strip. B is a 2-stack, C a single wide window, D a full 3-stack. A and E lie outside the viewport, so they are parked: macOS shows a 1-pt sliver of each at the left and right screen edges. On a ring, E is followed by A.

### 3.2 Invariants

The model keeps these; the unit tests check the operations that could break them.

- Every tiled window is in exactly one column of exactly one workspace.
- Every column holds 1 to `max_windows_per_column` (3) windows. A column that becomes empty is removed at once.
- A workspace's selection is one of its windows. It is empty only when the workspace is.
- Each display shows exactly one workspace, from its own range.
- A floating window belongs to exactly one workspace and is in no column.
- A saved layout read back is made to fit these: out-of-range workspaces and empty columns are dropped, widths kept within 5–100 %.

### 3.3 Widths and heights

- **Column width** is a proportion *p* of the display's working width *W*, with gap *g*: `width(p) = p·(W − g) − g`. With this formula, *n* columns of 1/*n* fill the screen exactly, with gaps between them and at both edges. Outer gaps come on top.
- **Width presets** are 1/3, 1/2 and 2/3 by default. The width keys cycle through them, nudge ±10 % (between 10 % and 100 %), or toggle full width. New columns start at `default_width` (1/2), or a rule's width.
- **Window heights** inside a column follow weights, equal by default. Nudging the focused window moves its share of the column by 10 % (keeping it between 10 % and 90 %); the others keep their proportions. "Reset height" returns one window to the default weight, and "balance" evens out the whole column.
- **Minimum widths are learned** (D11). When a window stays more than 16 pt wider than asked (smaller differences are apps rounding to their own grid), exowm remembers that width and makes the column at least that wide; the columns after it move over instead of being overlapped. Minimum heights aren't learned: a window that refuses a height keeps its own.

### 3.4 Viewport and scrolling

- Each workspace keeps its own scroll offset.
- When focus changes, the strip scrolls just enough to show the focused column fully, with its gap (`reveal = "minimal"`). With `reveal = "center"` it centres the column instead.
- A strip that fits on its display never scrolls, and sits at the left.
- A workspace with a single window gives it the whole working area (`single_window = "fill"`).
- Focus wraps from the last column to the first and back (`wrap_focus`).
- **The ring** (`circular = true`, the default). A strip wider than the screen is circular: past the last column comes the first, after a gap like any other, so going right keeps scrolling right instead of rewinding to the start. There is no end to stop at.
  - Each column is placed at its copy round the ring nearest the middle of the screen, so the seam sits opposite the screen: the columns after the ones on screen wait on the right, those before them on the left. The column just past each edge of the screen always waits on that side, so at the end of the strip the first column waits past it on the right, and at the start the last one waits on the left. When only one column is off the screen, it waits on the side the focus is heading.
  - A newly focused column comes in beside the one focused before, the shortest way round from there; a column exactly halfway round can't go the wrong way.
  - A column that crossed the seam while gliding comes in from the side it's on now, instead of crossing the screen.
  - Moving and stacking cross the seam too (§3.7). Focus always wraps on a ring.
  - `circular = false` gives the straight strip: it never shows empty space past either end, and wrapping focus scrolls back to the start.

### 3.5 Focus

- Each workspace remembers its selected window, which is the macOS key window while the workspace is in front.
- **Focus started by exowm** (a key): select the window, scroll it into view, then focus exactly that window, without bringing the app's other windows forward (§6.4). macOS reports the change back; exowm recognises it as an echo of its own action (§6.5).
- **Focus started elsewhere** (a click, ⌘-Tab, the Dock, an app raising a window, a new window): exowm follows. It selects that window and scrolls it into view; a window of a hidden workspace shows its workspace, and one on another display makes that display the focused one.
- Up and down move within a column, stopping at its ends.
- Each column remembers the window last focused in it, and focus arriving from another column lands there.
- When the focused window closes, exowm follows macOS if it focused another managed window, and otherwise focuses the workspace's previously selected window, or the column that slid into its place.
- There's no focus-follows-mouse.

### 3.6 Window lifecycle

| Event | Behaviour |
|---|---|
| New window | If exowm manages it (below): a new column right of the selected one, at the default width or its rule's, focused and scrolled into view. A rule can send it to another workspace. A floating window keeps its frame. |
| Close | The window leaves its column, an empty column is removed, and the strip closes the gap. Accessibility only reports a window destroyed once its app frees it, seconds later or never, so exowm also asks the window server which windows are on screen, every 0.4 s: a closed window goes within half a second. |
| Minimise | The window leaves the strip, and exowm remembers its place: its column's other windows, its spot among them, and its neighbours. Restored, it goes back there on its own workspace, which shows: into its old column if one of those windows is there with room, else between its old neighbours, else as a new column. |
| App hidden (⌘H) | Its windows leave, their places noted together so they come back in order when the app is shown. |
| Native full screen | Left to macOS: the window lives on its own Space. It leaves the strip, and goes back to its place afterwards. A window as big as a whole display (an app's own full screen) is left alone the same way. While a full-screen Space shows, windows Accessibility doesn't list stay (it only lists the current Space's). |
| Moved by the mouse | A tiled window dragged away snaps back to its place once the mouse is let go. A window that keeps moving itself is left alone after five tries in ten seconds. |
| App quits | Its windows leave, and their places wait for it to start again: windows it opens within a minute of starting go back to them, matched by title, then in order. exowm hears of quits from NSWorkspace and from the app's own `isTerminated` flag; an app that doesn't answer a rescan is checked for being gone, and every minute windows the window server no longer has are dropped. |
| Window recreated | Some apps (terminals, browsers) close a window and open a new one in its stead. A window of the same app that appears within 1.5 s takes the old one's place. |
| Hidden by its app | Some apps hide a window instead of closing it. One that leaves the screen while the rest of its display shows leaves the strip, and comes back to its place when shown again. |
| App becomes regular | Some apps (1Password) start as menu-bar-only apps and become ordinary ones when their window opens. exowm starts watching an app when it comes to the front as a regular app, and every minute. |
| exowm or the Mac restarts | The saved layout keeps each window's app and title. Windows whose app restarted meanwhile are recognised by app and title, then in order, and get their places back; an app that starts later gets its windows' places back as it opens them. |
| Sleep and wake | Once things settle, every window gets its frame again: displays going off and on can move windows. |

**Which windows exowm manages.** The checks run in this order:

1. **Not on the window server's normal level (0): ignored.** This covers always-on-top windows (picture-in-picture, meeting controls, palettes), which stay visible everywhere, and desktop and menu-bar windows. The level comes from the window server in one call for all windows, so it doesn't depend on how apps describe their windows, and a slow app can't delay it.
2. **Not role `AXWindow`, minimised, or in native full screen: ignored.**
3. **Owned by an app without a Dock icon: ignored.** Notification Centre, menu-bar utilities, other window managers' overlays.
4. **Not on screen: ignored until it is.** An app can make a window it never shows, which would otherwise be an empty column. A new window that isn't showing yet is looked at again for about a second. Parked windows count as on screen.
5. **Not subrole `AXStandardWindow`, or not resizable: floats.** Dialogs, panels, fixed-size windows. Some apps describe their windows the wrong way round, so what a window can do settles it: a "dialog" that can go full screen is a main window, and a "standard window" that can neither go full screen nor minimise is a dialog. JetBrains IDEs do both.
6. **Everything else is tiled.**

Rules (§3.8) override steps 5 and 6, and ⌥T overrides rules (§3.17). The window list (**List Windows** in the menu, or SIGUSR1) shows what exowm does with every window, and why.

### 3.7 Stack, pop and move

- **Stack left/right:** the focused window moves to the bottom of the neighbouring column, even out of a stack. Refused if that column already has 3 windows: the focus border blinks (macOS beeps without a border). The old column goes if it's empty.
- **Pop left/right:** only for a window sharing its column. It moves into a new column on that side, as wide as the old one.
- **Move left/right:** niri's "consume or expel": pops a stacked window, stacks a lone one.
- **Move up/down:** swaps the window with its neighbour in the column.
- **Move column left/right:** swaps whole columns.
- **On a ring** (§3.4), the first and last columns are neighbours: moving the last column right puts it past the first, and stacking from the last column goes into the first, and the reverse on the left. On a strip that fits on screen, the ends stay ends.
- Focus stays on the moved window. A window moved into another column gets the default height weight; the others keep theirs.

### 3.8 Floating windows and rules

- Floating windows keep whatever frame they have. exowm parks and unparks them with their workspace, and with presentation mode (§3.12).
- Focusing a tiled window brings its app forward, so floating windows end up behind the strip. exowm can't pin other apps' windows above the rest, so it keeps them one key away instead (§3.17).
- **Rules** match on `bundle_id`, `app` (the app's name), `title` (a regular expression) and `role` and `subrole`; every criterion a rule gives must match. They set `float`, `width` (of the window's new column) and `workspace`.
- All matching rules apply in file order, and later ones win. `float = true` floats a window exowm would tile; `float = false` tiles one it would float. Windows exowm ignores (§3.6, steps 1–4) stay ignored.
- Rules apply when a window appears, and to every window again whenever the rules change.
- The starter config has two: Finder and System Settings float.

### 3.9 Keeping windows on screen

exowm parks windows just past the edges of the screen: columns outside the viewport, and every window of a hidden workspace. Whatever happens to exowm, those windows must come back.

- **Quit** first moves every window fully on screen, then quits; it waits at most 2 seconds for a frozen app.
- **Pause** does the same, and stops managing windows until **Resume**: the rescue when something looks wrong. Every window it placed goes fully onto a display, strip columns partly past the edge included. Resuming starts afresh from the saved layout, forgetting which window had focus (it may be gone).
- **A crash** can't put windows back, so exowm runs under launchd when Open at Login is on, which starts it again within seconds; the new copy takes the parked windows back into its layout (§6.11). Without Open at Login, opening exowm again does the same.
- **Another tiling window manager** (OmniWM, AeroSpace, Amethyst, yabai) pauses exowm while it runs. Rectangle and Rectangle Pro only get a warning: they move a window only when asked, and exowm puts it back.
- **Signals:** SIGTERM quits as Quit does; SIGUSR2 toggles Pause; SIGUSR1 writes the window list.

### 3.10 Workspaces

- There are nine workspaces, "1"–"9", with optional labels (`[workspaces.labels]`, shown in the menu bar instead of the number). `[workspaces] count` limits how many the keys and menu offer.
- **Switch** (⌥1–9): the workspace shows on its own display (§3.11), replacing that display's workspace, whose windows park; focus goes there. Switching is instant.
- **Send** (⌥⇧1–9): the focused window leaves its column and becomes a new column right of the target workspace's selection, as wide as its old column. You go along, and the window keeps focus there; `[workspaces] follow = false` keeps you where you are instead. A focused floating window moves the same way.
- ⌃⌥Tab goes back and forth between the last two workspaces. ⌥⌘→ goes to the next one of the focused display's; "previous workspace" has no key by default, which keeps ⌥⌘← for browsers' "previous tab".
- **Floating windows** belong to the workspace they appeared on. They park with it and come back exactly where they were.
- **Following focus:** focus landing on a hidden workspace's window (a click, ⌘-Tab, the Dock) shows that workspace. For a second after exowm switches, focus reports from windows that just parked are ignored, so it can't bounce back.
- A window that left because it was minimised or its app hidden comes back to its own workspace. A rule can start an app on a given workspace.
- The menu-bar item shows each display's workspace (§3.11), and lists every workspace with its windows.

### 3.11 Displays

Several displays at once, in any arrangement: a laptop beside a monitor, or a monitor alone with the lid closed. There's nothing to configure.

- **Each display has its own range of workspaces** (D12). The workspaces the keys offer are shared out in order, left to right then top to bottom: with two displays, the left one has 1–4 and the right one 5–9; with three, 1–3, 4–6 and 7–9. The last display takes the spare one, and any workspaces beyond the keys'. Alone, a display has them all. So an app given its own workspace always comes back on the same display.
- **⌥1–9** shows a workspace on its own display, replacing that display's workspace, and focuses it. ⌥⇧1–9 sends a window to its workspace's display.
- **⌥D** focuses the next display, left to right then top to bottom. **⌥⇧D** sends the focused window to the workspace on the next display, and focus follows it. A window crossing displays jumps rather than glides, which would show it on both.
- **Next workspace** stays within the focused display's range, wrapping. ⌥← and ⌥→ stay on their display's strip.
- **A display connects or disconnects:** the ranges are shared out again. Each display shows the workspace of its range used last, and the one you were working on stays in front of you, on its own display. Unplugging and plugging back in returns the desk to how it was. Which workspaces were used last is saved, so a restart comes back the same way.
- **Bursts:** docking, the lid, and sleep and wake produce bursts of display changes. exowm waits until they settle (a second without changes), then lays out every visible workspace for its display. Widths are proportions, so columns scale with the screen. Floating windows go along with their workspace.
- **Parking never lands on another display** (§5): hidden workspaces park on the main display, at an edge no other display touches, and a column that would spill onto a neighbouring display is parked rather than shown in part.
- **The menu bar:** macOS puts the same status item on every display's menu bar, so it can't show each display its own number. It shows every display's workspace instead, left to right like the displays (`2 · 7`), the focused display's brighter. The Workspaces submenu has a section per display.

### 3.12 Centring and presentation

Both are moments, not layout: the window never leaves its column, and neither is saved across restarts.

- **Centre (⌥C)** scrolls so the focused column sits in the middle of the screen, even when that leaves empty space past an end of a straight strip. ⌥C again scrolls back to where the view was.
  - Focusing another column ends it, and scrolling carries on normally from there.
  - Moving within the column, moving the column, or stacking and popping keep it.
  - A column wider than the screen shows its left edge.
- **Presentation (⌥V)** shows the focused window alone in the middle of the screen, full height and `presentation_width` wide (⅔ by default; 1 covers the working area).
  - Every other window of the workspace parks at the edge on its own side, floating ones included; floating windows that open meanwhile, like a dialog of the presented window, show.
  - ⌥V again, and everything glides back: the window returns to its column, stack included.
  - Any other key ends it first, then does its job: ⌥→ ends it and focuses the next column. Switching workspaces and focusing another display keep it for when you come back.
  - Focus landing on another tiled window of the workspace ends it, and so does ⌘-Tab to a floating window it hid.
  - The focus border hides while presenting. With a floating window focused, ⌥V beeps.

### 3.13 Workspace switcher

⌥W shows every workspace at a glance, like ⌘-Tab does apps.

- **Hold and release:** hold ⌥ and tap W: a row of cards appears in the middle of the focused display, one per workspace the keys offer. The workspace shown before this one is picked, so a quick tap and release goes back and forth. More taps of W (⇧W goes back) or ⌥← / ⌥→ move along; letting go of ⌥ switches. ⌥1–9 goes straight to a workspace, Esc cancels, Return switches, and a click on a card switches to it.
- **Cards are miniatures** drawn from exowm's own layout rather than screenshots: each workspace's columns at their proportions, stacks split the same way, each window as its app's icon, and the part of a long strip on screen outlined. Underneath: the number and label, and "here", the display showing it, "empty", or how many windows it has. Screenshots would need the Screen Recording permission, which macOS asks about again every so often, and parked windows mostly stop drawing, so they'd be stale.
- The switcher never takes keyboard focus from the window in use: exowm's own keys drive it, and it notices the modifier being let go by watching the modifier keys.

### 3.14 Full-width mode

Half a small screen is too narrow to work in. ⌃⌥F shows every column of the focused display full width, and again gives each its own width back.

- **A way of showing, not a resize:** columns keep their own widths; the layout draws each one full width while the mode is on, so turning it off puts every width back exactly. Stacks stay stacked.
- **It belongs to the display:** every workspace on it shows full width, and the display remembers it across restarts and unplugging: turn it on once on a small office monitor, and it's on whenever that monitor is plugged in.
- The width keys (⌥. ⌥, ⌥= ⌥- ⌥⇧F) turn it off first, then change the width: a width you can't see change would be confusing.

### 3.15 Column switcher

⌥Tab goes along the columns of the workspace you're on, like the ⌥W switcher does workspaces, and works the same way: hold ⌥, tap Tab to move on (⇧Tab back, or ⌥← / ⌥→), let go to go there; Esc cancels, Return or a click goes.

- **Strip order:** the cards are the columns left to right, starting on the next one along (the previous one with ⇧). ⌥← and ⌥→ cover the strip one step at a time; the switcher shows it all at once.
- **One card per column:** its windows stacked as their apps' icons, the title of the one that last had focus, and its apps. Going to a column focuses that window.
- **Floating windows** come after the columns, one card each, marked "floating" (§3.17).

### 3.16 Rebalancing

⌃⌥B gives every workspace's columns new widths for the display they're on, and pressed again, before any width changes otherwise, gives the old ones back. Full-width mode (§3.14) ends, to show them. Each column's width comes from, in order:

1. **A rule's width** for one of its windows, as it is: someone set it on purpose.
2. **The width last chosen for its app** with the width keys (⌥. ⌥, ⌥= ⌥-), which exowm remembers in points, by bundle ID, across restarts. Points rather than a proportion, so the same choice suits any display: it's taken up to the narrowest preset at least that wide.
3. **The default width,** taken up through the presets to at least `comfortable_width` (1200 pt), and to full width if no preset is that wide: half of a 3008-pt monitor, but all of a 1728-pt laptop screen.

Columns that together come short of the screen then widen in proportion to fill it: a lone column goes full width, a third and a half become 40 % and 60 %. More than fit just scroll.

### 3.17 Reaching floating windows

exowm can't keep another app's window above the others: window levels belong to each app, and changing them takes SIP off. So floating windows stay one key away, neither always in front nor lost behind:

- **⌥Tab lists them** after the columns (§3.15). Picking one brings it forward with focus.
- **⌥F brings the workspace's floating windows to the front** in a staircase: each keeps its size, the group in the middle of the screen, each 36 pt right and down from the one before, so none hides another. They come forward one after another, 80 ms apart, the one focused last on top with focus (all at once, which app's window ended on top would be down to chance). From one of them, ⌥F tucks them all away instead, parked at the edge like a hidden workspace's windows, and focus goes back to the strip; ⌥F again, or bringing one's app forward (⌘-Tab, the Dock), brings them back. Tucked windows stay tucked across workspace switches.
- **⌥T floats the focused window, or tiles it:** a tiled window leaves the strip and floats in the middle of the screen at 60 % by 70 % of it, a step on from the workspace's other floating windows; a floating one joins the strip as a new column, at its rule's width or the default. exowm keeps to that choice while the window is around, whatever its rules or type say ("floated with ⌥T" in the window list).

---

## 4. Commands and default keys

Every key can be changed, in the settings window's Keys tab or the `[keys]` section of the config, where each command has a name (`focus.left`, `stack.right`, `width.next`…); `"none"` leaves a command without a key. The starter config lists every command with its default.

**The modifier.** On many keyboard layouts ⌥ with a letter or digit types a character (⌥L is @ on a German Mac keyboard, ⌥5 and ⌥6 are brackets), which exowm's keys would take away. `[keys] modifier = "ctrl+opt"`, also on the Keys tab, makes every default key use ⌃⌥ instead of ⌥; defaults that already add ⌃ or ⌘ to ⌥ (⌃⌥Tab, ⌥⌘→) take ⌃⌥⌘, so no two collide. Keys set by hand stay as written. ⌃⌥ is also VoiceOver's modifier, which only matters with VoiceOver on.

| Command | Name | Default key | Notes |
|---|---|---|---|
| Focus left / right | `focus.left` / `focus.right` | ⌥← / ⌥→ | Wraps; round the ring (§3.4) |
| Focus up / down | `focus.up` / `focus.down` | ⌥↑ / ⌥↓ | Within the column |
| Column switcher | `column.switcher` / `column.switcher-back` | ⌥Tab / ⌥⇧Tab | Hold ⌥, tap to move on, let go to go there (§3.15) |
| Move window left / right | `move.left` / `move.right` | ⌥⇧← / ⌥⇧→ | Stacks if alone, pops if stacked |
| Move window up / down | `move.up` / `move.down` | ⌥⇧↑ / ⌥⇧↓ | Within the column |
| Stack into the column left / right | `stack.left` / `stack.right` | ⌥[ / ⌥] | Refused into a full column |
| Pop out left / right | `pop.left` / `pop.right` | ⌥⇧[ / ⌥⇧] | |
| Move column left / right | `column.left` / `column.right` | ⌃⌥⇧← / ⌃⌥⇧→ | Across the seam on a ring |
| Next / previous width preset | `width.next` / `width.previous` | ⌥. / ⌥, | |
| Column width ±10 % | `width.grow` / `width.shrink` | ⌥= / ⌥- | |
| Toggle full width | `width.full` | ⌥⇧F | |
| Full-width mode | `width.full-display` | ⌃⌥F | Every column of the display (§3.14) |
| Rebalance | `width.rebalance` | ⌃⌥B | Every workspace; again to undo (§3.16) |
| Window taller / shorter | `height.grow` / `height.shrink` | ⌥⇧= / ⌥⇧- | |
| Reset window height | `height.reset` | ⌃⌥R | |
| Balance the column | `height.balance` | ⌥⇧B | |
| Centre column | `column.center` | ⌥C | Again to scroll back (§3.12) |
| Present window | `present` | ⌥V | Again to put everything back (§3.12) |
| Float or tile the window | `float.toggle` | ⌥T | §3.17 |
| Floating windows | `float.show` | ⌥F | To the front, or tucked away (§3.17) |
| Switch to workspace 1–9 | `workspace.1` … `workspace.9` | ⌥1–9 | |
| Send window to workspace 1–9 | `send.1` … `send.9` | ⌥⇧1–9 | And follow it (§3.10) |
| Back and forth | `workspace.back-and-forth` | ⌃⌥Tab | |
| Workspace switcher | `workspace.switcher` / `workspace.switcher-back` | ⌥W / ⌥⇧W | §3.13 |
| Next / previous workspace | `workspace.next` / `workspace.previous` | ⌥⌘→ / none | On the focused display |
| Focus the next display | `display.next` | ⌥D | |
| Send window to the next display | `send.display.next` | ⌥⇧D | Focus follows it |

The menu has the rest: Pause, Settings…, the config file, the window list, Open at Login and Quit (§6.7).

Hotkeys use Carbon's `RegisterEventHotKey`, which needs no permission. A key another app already registered can't be taken; exowm logs it.

---

## 5. Layout algorithm

`Layout.frames` and `Layout.placement` in ExoCore are pure functions of a workspace, a display's working area and the settings.

**Inputs:** the workspace (columns, selection, scroll offset *v*), the display's working area *A* (its visible frame minus outer gaps), and the gap *g*. In full-width mode (§3.14) the workspace is first widened: every column at 1.

1. **Widths.** *wᵢ* = width(*pᵢ*), capped at *A*.width − 2*g*, then raised to the widest learned minimum width among the column's windows.
2. **Strip positions.** *s₀* = 0 and *sᵢ₊₁* = *sᵢ* + *wᵢ* + *g*. Column *i*'s left edge on screen is *xᵢ* = *A*.minX + *g* + *sᵢ* − *v*.
3. **The ring.** When the strip is wider than *A*.width − 2*g* and `circular` is on, it is a ring of length *L* = strip width + *g*. Each column is placed at its copy (*sᵢ* + *kL*) whose centre is nearest the middle of the screen, and *v* is kept within 0 to *L*.
4. **Reveal.** Straight strip, minimal: if *x*sel < *A*.minX + *g*, decrease *v* by the difference; if *x*sel + *w*sel > *A*.maxX − *g*, increase *v* by the overflow; then keep *v* within the strip's ends (0 if the strip fits). On a ring the same, from the selected column's copy beside the column focused before, with no ends. A column centred with ⌥C, or with `reveal = "center"`, gets *v* so it sits in the middle.
5. **Heights.** In a column of *k* windows, *H* = *A*.height − (*k* + 1)·*g* is shared out by weight. Windows stack from the top with *g* between them.
6. **Parking.** A window whose frame misses *A* entirely gets a parked frame instead:
   - same y, with x = *A*.minX − width + 1 (left edge) or x = *A*.maxX − 1 (right edge), on the side where its column lies;
   - the opposite edge if that one would overlap another display, and the bottom-right corner if both would;
   - with another display on one side, a column that would spill onto it is parked rather than shown in part, since macOS doesn't clip windows to a display;
   - hidden workspaces park the same way, on the main display.
7. **Special cases.** A lone window gets *A* inset by *g* when `single_window = "fill"`. A presented window (§3.12) gets `presentation_width`, full height, centred in *A*; every other window of its workspace is pushed off the screen on its side, and parks.

**Worked example.** A 3008 × 1662-pt working area, *g* = 16, the straight strip:
- Two 1/2 columns are 1480 pt wide, at x = 16 and x = 1512.
- A third, 1/3 column (981 pt) would start at x = 3008: fully off screen, so it parks at the right edge.
- Focusing it increases *v* by 997 pt. The first column then ends at x = 499, two-thirds off screen, which macOS allows as long as part of the window stays visible.
- On the ring (the default), the strip is 3973 pt long; focusing the first column again from the third scrolls on to the right, past the seam, instead of back.

---

## 6. Architecture

### 6.1 Package layout

```
exowm/
├── Package.swift
├── Sources/
│   ├── ExoCore/       pure Swift, no AppKit: model, commands, layout, rules, config, springs,
│   │                  release versions and when to offer them
│   ├── ExoMac/        macOS glue: Accessibility, window server, displays, hotkeys, focus,
│   │                  border and switcher panels, config and state files, login item, updates
│   └── exowm/         the app: menu-bar agent, WindowManager (the controller), Settings/ (SwiftUI),
│                      the updater and its window
├── Tests/ExoCoreTests/
├── Scripts/           dev.sh, release.sh, icon.swift
├── Resources/         Info.plist, LaunchAgent.plist, AppIcon.icns
└── DESIGN.md · README.md · LICENSE · NOTICE · VERSION · Makefile
```

**Rule:** ExoCore never imports AppKit or ApplicationServices, so the whole model, layout and config can be tested without a GUI session or permissions.

### 6.2 Runtime pipeline

```
inputs: hotkeys · AX notifications · NSWorkspace · display changes · config file · timers
  │
  ▼
1. Events ........... on the main actor, in order; display changes wait for a quiet second
2. Controller ....... WindowManager: event → model change; echoes of exowm's own writes and
                      focus changes are recognised and dropped
3. Model ............ ExoCore's Workspaces and Workspace                      [unit-tested]
4. Layout ........... model + displays → target frames and parking           [unit-tested]
5. Motion ........... display-link springs moving windows along the strip
6. Writers .......... per-app Accessibility queues: positions every frame, sizes as needed
7. Overlays ......... focus border, switcher, menu-bar item
  │
  └─▶ every write comes back as AX notifications ("echoes") → 1, recognised in 2
```

It keeps three rules from OmniWM's pipeline:

- **One writer.** Every model change happens on the main actor.
- **Frames are derived.** Target frames and overlays are always computed from the model, never patched by hand.
- **The model is pure.** Workspaces, layout and config can be tested without macOS.

### 6.3 Threads

- **Main actor:** events, model, layout, animation ticks, overlays.
- **One serial queue per app:** that app's window reading and writes. Accessibility observers deliver their notifications on the main run loop.
  - A hung app only stalls its own queue.
  - Accessibility calls time out after 1 s (`AXUIElementSetMessagingTimeout`).
- **Latest wins:** each window has a one-slot mailbox for pending writes. A new target replaces one that hasn't been sent yet, so a slow app lags behind instead of piling up a queue, and skips animation frames rather than falling behind.

### 6.4 Talking to macOS

**Public APIs**

- **Accessibility** (`AXUIElement`, `AXObserver`): each window's role, subrole, title, frame, minimised and full-screen state, and what it can do; setting position and size; raising. Notifications: window created, destroyed, moved, resized, minimised and restored, focused window changed.
- **`NSWorkspace`:** apps launched, terminated, activated, hidden and shown; the active Space changing; sleep and wake.
- **`NSScreen`:** frames, visible frames, display links, display changes.
- **Core Graphics window list** (`CGWindowListCopyWindowInfo`): every window's level, owner, bounds and whether it's on screen, in one call, straight from the window server, with no permission needed.
- **Carbon `RegisterEventHotKey`:** global hotkeys.
- **`SMAppService`:** Open at Login, through a launch agent (§6.11).

**Private APIs.** Copied from OmniWM (§8). Each is looked up at run time (`dlsym`), not linked, and has a fallback: a function a macOS update removed must not stop exowm from starting with nothing to say why.

- **`_AXUIElementGetWindow`:** a window's number from its Accessibility element. Without it exowm can't tell windows apart, so it stays paused, saying this version of macOS isn't supported yet.
- **`_SLPSSetFrontProcessWithOptions` and `SLPSPostEventRecordTo`** (with `GetProcessForPID`): focus exactly one window without bringing all its app's windows forward. Without them, exowm activates the app, makes the window its main one and raises it: less precise with several windows of one app.
- **The SkyLight window query** (`SLSWindowQueryWindows`, `SLSWindowIteratorGetResolvedCornerRadii`): how rounded the window server draws a window's corners, for the focus border. Without it the border assumes 16 pt.

**Not used.** SkyLight's batch moves (`SLSMoveWindow`, transaction moves), which OmniWM uses, refuse other apps' windows to exowm (error 1000, or silently ignored); Accessibility moves take 0.2–1.6 ms on average, at worst about 8 ms, which leaves time to spare in a 120 Hz frame. SkyLight window ordering isn't needed either: AppKit's `NSWindow.order(_:relativeTo:)` accepts another app's window number, which keeps the focus border right below its window.

### 6.5 Writing frames and ignoring echoes

- **Order:** position, then size, then read back. Moving first lets the new size fit where the window is going (some apps shrink a window that would run off the bottom of the screen). If the window still isn't right, one more position–size–position pass (Rectangle's order) catches apps that shift themselves while resizing.
- **Only changes are sent:** a window whose target frame hasn't changed isn't written again.
- **Verifying:** apps round sizes (terminal cell grids) or refuse them (built-in minimum sizes). Differences up to 16 pt are accepted. A window that stays wider than asked teaches exowm its minimum width (§3.3), but only if it's still wider half a second later, and after exowm asks once more: apps can be slow to resize, like one that just moved to another display. The width keys forget a column's learned minimums and try again, so a wrong one never sticks.
- **Chromium and Electron apps** may turn on `AXEnhancedUserInterface`, which makes their windows animate when moved. exowm switches it off around its writes (a trick from Rectangle and yabai). Checking it costs a round trip, so animation steps rely on what the app's last resize found.
- **Animation steps** only set the position and aren't read back. A step that arrives while a full frame is still waiting takes that frame's place but keeps its size.
- **Frame echoes:** a move or resize reported within 0.8 s of exowm's own write is its echo. Anything else means the user or the app moved the window: once the mouse is let go, exowm puts it back (§3.6).
- **Focus echoes:** before focusing a window, exowm records an intent, the window and a 600-ms deadline. A matching focus notification confirms it instead of counting as a user action, and other focus changes during the hand-off are ignored.

### 6.6 Animation

- **Clock:** a `CADisplayLink` on the fastest display, at its full rate (120 Hz on ProMotion screens). Windows on a slower display get steps it doesn't show. Each tick carries the time its frame will be shown, and the springs are sampled for that moment. The clock runs only while something moves, and is rebuilt after display changes.
- **Motion:** each moving window has a spring for x and one for y (OmniWM's `SpringAnimation`, §8: critically damped, stiffness 800, about ⅓ s). A new command during a glide starts from where the window is and keeps its speed, so quick presses blend into one motion. Scrolling is every target shifting together.
- **Along the strip:** springs move a window's position on the strip, before parking. Each frame, a window entirely off screen is parked at the edge. So windows entering or leaving the screen move with their neighbours, and stop at the edge.
- **Sizes** change once, at the start, where the window is, because each resize makes the app redo its layout. On arrival the full frame is written and read back, as without animation (§6.5).
- **What glides:** commands, focus following a click or ⌘-Tab, windows joining or leaving the strip, config changes, snapping back after a drag. **Instant:** workspace switches, startup, display changes, hidden workspaces, and windows crossing displays.
- **Settings:** `stiffness` (50–5000; higher is faster) and `damping_ratio` (0.1–2; 1 stops without overshooting, lower bounces). With `animation.enabled = false` or macOS Reduce Motion on, windows jump straight to their targets.

### 6.7 Overlays and the menu

- **Focus border:** a transparent, click-through, non-activating panel drawing a ring around the focused window.
  - It sits at the normal window level, ordered right below that window (`NSWindow.order(_:relativeTo:)`), so the ring shows in the gap around the window and never covers it. It is tucked back below the window whenever focus changes, in case the window was raised.
  - It follows the animated frame on every tick, and hugs the frame the window really ended up with (terminals round to their cell grid).
  - Its corners match the window's: the window server's corner radius plus the ring's width.
  - It shows only while a tiled window of the shown workspace has focus: not in presentation mode, for floating and unmanaged windows, for apps with no focused window (clicking the desktop), while a window is dragged, after a Space change until focus is known again, or while exowm is paused.
  - A refused command (stacking into a full column) makes it blink; macOS beeps when no ring is showing.
  - 5 pt of #0091FF by default, set in `[border]`.
- **Switchers:** a non-activating panel of cards in the middle of the focused display (§3.13, §3.15).
- **Menu-bar item:** the app icon's three columns as a template image, with each display's workspace (§3.11); a warning or pause symbol replaces the columns while exowm isn't managing windows. Its menu: the version; Accessibility and management status; other window managers running; the config's status, with any warnings; Workspaces; Pause; Settings… (⌘,); Check for Updates… (§6.12); Open Config File; Reload Config; List Windows and Open Window List; Open at Login; Quit.
- exowm never manages its own windows.

### 6.8 Config and state

- **File:** `~/.config/exowm/config.toml`, honouring `XDG_CONFIG_HOME`. Dev builds use `~/.config/exowm-dev/`.
- **Live reload:** exowm watches the folder as well as the file, because editors save by replacing it; it waits 200 ms for writes to settle, then parses and applies everything at once.
- **Parser:** swift-toml (MIT).
- **Problems:** a TOML syntax error, or a value of the wrong type, rejects the whole file: exowm keeps the last good config and shows why in the menu. Anything else is skipped with a warning in the menu, and the rest applies: an unknown setting, a value out of range, an unknown command, a key it can't read, an unusable rule.
- **Keys:** `"command" = "modifiers+key"`, with ctrl, opt, shift and cmd; `"none"` turns a command's key off. A key set in the config wins over a default using the same key; two set ones on one key keep the first by name, with a warning.
- **First run:** exowm writes a starter file with every setting commented out at its default and explained, every command with its default key, and two rules.
- **Runtime state** (not config) lives in `~/.local/state/exowm/state.json`, honouring `XDG_STATE_HOME`: every workspace's columns, selection and scroll offset; floating windows' workspaces; the order workspaces were used in (what each display shows); which displays are in full-width mode; learned minimum widths; each window's app and title, to recognise windows whose app restarted (§3.6); and the widths chosen for each app (§3.16). It's written a second after changes settle, and when exowm stops. Damaged or unreadable, it's cleaned up or ignored (§3.2), never fatal.

```toml
# ~/.config/exowm/config.toml (applies on save)

[layout]
gap = 16
outer_gap = 0
width_presets = [0.3333, 0.5, 0.6667]
default_width = 0.5
max_windows_per_column = 3
reveal = "minimal"          # "minimal" | "center"
wrap_focus = true
circular = true             # a strip wider than the screen is a ring
single_window = "fill"      # "fill" | "keep"
presentation_width = 0.6667 # the window ⌥V shows alone
comfortable_width = 1200    # points: the narrowest ⌃⌥B makes a column at the default width

[animation]
enabled = true
stiffness = 800
damping_ratio = 1.0

[border]
enabled = true
width = 5
color = "#0091FF"           # "#RRGGBB" or "#RRGGBBAA"

[workspaces]
count = 9
follow = true               # sending a window to a workspace takes you there

[workspaces.labels]
"1" = "code"

[updates]
check = true                # look for a new release once a day (§6.12)

[keys]
modifier = "opt"            # "opt" | "ctrl+opt" (§4)
"width.full" = "opt+shift+m"

[[rules]]
bundle_id = "com.apple.finder"
float = true

[[rules]]
app = "IntelliJ IDEA"
title = "^Run/Debug Configurations$"
float = true
```

### 6.9 Settings window

**Settings…** (⌘,) in the menu opens a window with a tab per part of config.toml: Layout, Animation, Border, Workspaces, Keys, Rules and Updates. The file stays the source of truth, for sharing and versioning.

- **It edits the file as written** (`ConfigDocument`): each setting is either set or left at its default, and values exowm can't use are kept as they are. A control shows the default while its setting isn't set; the arrow beside a set one puts it back, which comments its line out again.
- **Changes apply live.** A quarter of a second after the last change, the window rewrites config.toml and exowm reloads it, so the gap or the border colour changes on screen while you drag.
- **The file is rewritten in the starter file's layout:** every setting with its explanation, defaults commented out, set values uncommented, so a change in the window is a one-line change in the file. Hand-written comments and layout don't survive that; when the file has any, the window says so and edits nothing until you allow rewriting. A file whose every line is in the rewrite, in order, loses nothing: one written by an older exowm, before a setting was added, is rewritten without asking.
- **Edits elsewhere show up:** when the file changes in an editor, the window follows. A file that doesn't parse can't be edited in the window; it says why and offers to open the file.
- **Keys:** every command under a heading, with a search field, and the modifier switch (§4). Clicking a shortcut records the next keys pressed with a modifier; Esc cancels, Delete alone leaves the command without a key, and recording a command's default comments its line out again. exowm's own keys stand aside while recording (until it ends, the window closes or exowm goes to the background). A key two commands share gets a warning on both rows.
- **Rules:** in the file's order, which matters since later rules win; each opens to edit what it matches and what it does, and moves up or down. Text fields save on Return or when you leave them, since a rule change re-applies the rules to every window. **Add rule for a window** lists the apps of the windows exowm manages: a rule for all an app's windows (its bundle ID), or for one window (its title, as an exact regular expression). A rule's workspace shows which display it's on.

### 6.10 Coordinates

exowm uses one coordinate space everywhere: global, with the origin at the top-left of the main display and y pointing down, as Accessibility and the window server use. `NSScreen` frames (origin at the bottom-left) are converted once, at the ExoMac boundary.

### 6.11 Starting at login, and after a crash

- **Open at Login** registers a launch agent bundled in the app (`Contents/Library/LaunchAgents/<bundle ID>.plist`, through `SMAppService.agent`). launchd starts exowm at login, and again whenever it exits abnormally (`KeepAlive` on unsuccessful exit), at most every 5 seconds (`ThrottleInterval`): the new copy takes the parked windows back into its layout (§3.9). Quit exits normally, so it stays quit. A login item from before 1.8 (the app itself) moves to the agent at launch.
- **launchd's copy is the one that runs:** with Open at Login on, a copy opened any other way (Finder, Spotlight, `make run`) asks launchd to start exowm (`launchctl kickstart`) and quits, so the copy that keeps running is always one launchd restarts.
- **One exowm at a time:** two copies would fight over the windows. A starting copy gives another up to two seconds to quit (a hand-over overlaps for a moment), then leaves quietly if it hasn't (exit 0, which launchd doesn't restart).
- launchd's copy runs as `Contents/MacOS/exowm`, without the app's path: `Scripts/dev.sh` asks launchd for it when quitting the running copy.

### 6.12 Updates

- **Checking:** unless `[updates] check = false` (the Updates tab), a release build asks GitHub for the latest release (`api.github.com/repos/exo7-ca/exowm/releases/latest`) a minute after launch, then whenever a day has gone by since the last answer, looked at hourly so a Mac that slept catches up. Drafts, pre-releases and releases without `exowm-<version>.zip` don't count. **Check for Updates…** in the menu asks at once and always answers, "up to date" included. exowm Dev only checks when asked.
- **Offering:** a version newer than the running one shows the update window, with the release notes: **Install and Relaunch**, **Skip This Version** (daily checks don't offer it again; asking does, and a later version is offered as usual) or **Later** (offered again at the next daily check). It's an ordinary window, not a modal alert: a modal run loop would stop the Accessibility observers, which run in the default mode, and with them window management.
- **Installing:** the zip is downloaded next to the app (same volume), unzipped with `ditto`, and installed only if its code signature is valid, checked strictly, and satisfies the running app's designated requirement: the same bundle ID, signed by the same Developer ID team. That's also what macOS checks to keep the Accessibility permission, so an update that installs keeps it. The new app takes the old one's place with one rename (`FileManager.replaceItemAt`); the running copy goes on from the old files.
- **Relaunching:** the running copy opens the new app as a new instance, passing its own process ID (`--after-update-of`), then quits the usual way, putting windows back on screen. The new copy waits up to 15 seconds for it to go before anything else, then starts as at any launch: with Open at Login on, it hands over to launchd (§6.11).
- **When it can't install** (exowm Dev, a copy not signed with a Developer ID, one macOS runs from a read-only translocated place, or a folder exowm can't write to), the window offers the release page instead; so does a failed install, which leaves the app as it was.

---

## 7. macOS pitfalls and how exowm handles them

| Pitfall | exowm's answer |
|---|---|
| Windows can't be fully off screen | Park them as a 1-pt sliver at an edge |
| A parked window can show on a neighbouring display, since macOS doesn't clip windows to one | Park only at edges no other display touches; park columns that would spill over |
| Apps move themselves back on screen | Put them back once the mouse is let go; leave alone one that keeps fighting |
| Slow or hung apps block Accessibility calls | Per-app queues, 1-s timeouts, a latest-wins mailbox |
| SkyLight won't move other apps' windows | Animate through Accessibility: position-only writes every frame, sizes once per change |
| Window corner radii differ between windows | Ask the window server for each window's radius; fall back to 16 pt |
| Apps round or refuse sizes | Accept small differences; learn minimum widths and widen the column |
| exowm's own moves and focus changes come back as events | Frame and focus echo filters |
| Activating an app raises all its windows | Focus a single window through private functions, with a public fallback |
| Private functions can disappear in a macOS update | Look them up at run time, with fallbacks |
| Apps describe their own windows oddly to Accessibility | Manage only windows on the normal level; class windows by what they can do |
| Apps recreate windows (terminals, browsers) | The new window inherits the old one's place within 1.5 s |
| Native full screen | Hands off; keep the window's place |
| Accessibility only lists windows of the current Space | A window it doesn't list is gone only if the window server doesn't have it either |
| Accessibility reports closed windows late, or never | Ask the window server which windows are on screen, every 0.4 s |
| Apps quit without NSWorkspace saying so | Also watch each app's `isTerminated`; check apps that don't answer; every minute, drop windows the window server no longer has |
| Apps make windows they never show | Only windows on screen join the strip |
| Apps become regular only when their window opens (1Password) | Start watching apps when they come to the front, and every minute |
| Windows get shuffled across sleep and wake | Once things settle, every window gets its frame again |
| Docking, the lid and sleep and wake change displays in bursts | Wait for a quiet second, then redo the layout for every display |
| Several native Spaces | Manage only the current Space of each display |
| Missed notifications | Rescan on triggers and every minute |
| exowm quits or crashes with windows parked | Unpark everything on Quit and Pause; launchd restarts a crashed exowm, which takes the windows back |
| A damaged saved layout | Clean it up as it's read; never crash on it |
| Two copies of exowm | One at a time; a hand-over waits for the other to quit |
| ⌥ types characters on many keyboard layouts | One setting moves every default key to ⌃⌥ |
| 1-pt slivers visible at screen edges | Accepted; edge masks could come later (§11) |
| The Accessibility permission lost on every rebuild | A stable signing identity |
| Another window manager running | Pause while a tiling one runs; only warn for Rectangle and Rectangle Pro |

---

## 8. Code from OmniWM

[OmniWM](https://github.com/OmniNull/OmniWM) is a GPL-2.0-only window manager for macOS. Its [architecture guide](https://omniwm.app/developers/architecture/) is worth reading: it's effectively a catalogue of macOS window-manager bugs and their fixes. exowm has its own model, layout and Accessibility layer (D8), and copies a few standalone files, each recorded in `NOTICE` with the commit it came from:

| exowm file | From OmniWM | Changes |
|---|---|---|
| `Sources/ExoCore/SpringAnimation.swift` | `Core/Animation/SpringAnimation.swift` | None; its `clamped(to:)` helper comes from a small stand-in |
| `Sources/ExoMac/PrivateAPIs.swift` | `Core/PrivateAPIs.swift` | Private functions looked up at run time (§6.4); its diagnostics go to a small stand-in that logs them |

exowm also takes ideas without code: the opposite-edge parking rule (OmniWM's `SideHiding`), per-app Accessibility threads and frame verification, the focus-intent ledger, the focus border's ordering, and the dev build script.

**Importing a file**

1. Pin one OmniWM commit.
2. Copy the file unchanged, in its own commit: "Import X.swift from OmniNull/OmniWM@\<sha\>".
3. Keep its licence and copyright header. Add a "Modified for exowm by …, \<date\>" note with the first change.
4. List it in `NOTICE`, with the commit and whether it was modified.
5. To pick up upstream fixes later, run `git diff <sha>..main -- <path>` in an OmniWM checkout.

---

## 9. Development

**Requirements:** an Apple Silicon Mac on macOS 26 or later, and Xcode with Swift 6.2 or later. The Makefile calls `xcrun swift`, so a stray `swift` earlier on the PATH doesn't matter.

**macOS settings exowm works best with:** "Displays have separate Spaces" on (the default); macOS's own window tiling (dragging to screen edges) off; Stage Manager off; one native Space per display.

**Permissions:** Accessibility only. Hotkeys need nothing more, and the switchers draw from exowm's own layout, so no Screen Recording.

**Building**

| Command | What it does |
|---|---|
| `make run` | Builds, bundles **exowm Dev.app** (bundle ID `com.jfboily.exowm.dev`, its own config and state in `exowm-dev` folders), signs it, installs it in `~/Applications` and launches it, quitting the running copy first |
| `make test` | Runs the ExoCore unit tests |
| `make release` | Builds an optimized **exowm.app** (`com.jfboily.exowm`), signs it and zips it as `build/exowm-<version>.zip` |
| `make icon` | Redraws `Resources/AppIcon.icns` from `Scripts/icon.swift` |
| `make logs` | Streams exowm's log |

**Releases** are made by GitHub Actions: pushing a version tag builds exowm, signs it with the Developer ID certificate, has Apple notarize it, and publishes a GitHub release with the zip; the tests run on every push. [RELEASING.md](RELEASING.md) has the one-time setup and the steps.

Both builds are signed with a stable identity (an Apple Development certificate, or a Developer ID when there is one, preferred for releases), so the Accessibility permission survives rebuilds. The version comes from `VERSION`; the build number counts commits, so it names the commit a build came from. exowm Dev and exowm are separate apps: don't run both at once, they'd fight over the windows.

**Looking inside:** `os.Logger`, subsystem the bundle ID, categories app, windows, layout, ax and focus. **List Windows** (or SIGUSR1) writes every window exowm sees, with its bundle ID, frame, Accessibility role and subrole, and what exowm does with it and why, to `windows.txt` in the state folder.

---

## 10. Testing

- **Unit tests** (Swift Testing, 227 of them) cover ExoCore: every command and its edge cases (full columns, wrapping, the ring's seam, empty workspaces, the last window closing), layout and parking with worked numbers, displays connecting and disconnecting, saving and restoring the layout (damaged files included), recognising windows after an app restarts, eligibility and rules, the config and the file the settings window writes, keys and their clashes, rebalancing and full-width mode.
- **The app** (ExoMac and exowm) talks to live windows and is tested by hand on real apps: browsers, editors and IDEs, terminals, mail and chat apps, Finder and System Settings, including docking and undocking with stacked and parked windows, sleep and wake, and app restarts.

---

## 11. Not built (yet)

- Trackpad scrolling of the strip (it may need the Input Monitoring permission).
- Tabbed columns: a column showing one window at full height, with the others behind tabs.
- Configured minimum and maximum sizes, and minimum heights.
- Dragging windows to reorder the strip.
- An animated workspace switch.
- Edge masks hiding the 1-pt slivers of parked windows.
- An overview, dimming of unfocused windows, a minimap, and an IPC or command-line interface.

---

## 12. Licensing

- exowm is GPL-2.0-only (D1). `LICENSE` holds the GPL v2 text.
- New files start with:
  ```swift
  // SPDX-License-Identifier: GPL-2.0-only
  // Copyright (C) 2026 <your name>
  ```
- Files from OmniWM keep their header and get a modification note (§8).
- Dependencies must be compatible with GPL-2.0-only: MIT, BSD and zlib are fine; Apache-2.0 and GPL-3.0 are not. Today there's one, swift-toml (MIT), which includes toml++ (MIT).
- `NOTICE` lists every third-party file and package, with its origin.

---

## 13. Version history

- *1.0 (2026-09-30):* the strip with stacks, workspaces, live config, animations, the focus border, centring and presentation, several displays, and windows that come back to their places.
- *1.1 (2026-09-30):* the ⌥W workspace switcher. *1.1.1:* windows classed by what they can do (JetBrains IDEs); a fuller window list. *1.1.2:* the app icon, and its columns in the menu bar.
- *1.2 (2026-10-22):* each display has its own range of workspaces; ⌥⇧D sends a window to the next display.
- *1.3 (2026-10-23):* the settings window. *1.3.1:* Pause puts every window fully on screen; SIGUSR2 toggles it.
- *1.4 (2026-10-30):* full-width mode and the ⌥Tab column switcher.
- *1.5 (2026-11-13):* the circular strip, and rebalancing.
- *1.6 (2026-11-13):* floating windows one key away (⌥Tab, ⌥F, ⌥T); apps that become regular after launching are managed.
- *1.7 (2026-11-18):* sending a window to a workspace takes you along.
- *1.8 (2026-11-20):* hardening before distribution: damaged saved layouts, private functions looked up at run time, restarting after a crash, the ⌃⌥ modifier, moving across the ring's seam.
- *1.8.1 (2026-11-20):* the first release published on GitHub, built, signed and notarized there; the starter config floats Finder and System Settings.
- *1.8.2 (2026-12-18):* at either end of the circular strip, the column from the other end waits past it, ready to come in.
- *1.9 (2026-12-18):* updates from GitHub releases: a daily check (`[updates] check`), Check for Updates… in the menu, and an update window to install, skip or wait; settings files from older versions are rewritten without asking.
