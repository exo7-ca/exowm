# exowm — Design

> **Status:** 1.8 · 2026-11-20 · living document · M0–M9 done, plus the ⌥W switcher
> **Licence:** GPL-2.0-only (§12)
>
> **❓Qn** marks an open question, listed in §13. Everything else is the current proposal and can change.

---

## 1. What exowm is

exowm is a personal window manager for macOS. It lays windows out on an endless horizontal **strip of columns**: the scrolling model of niri and PaperWM, as popularised on macOS by ChainYourMac. Each column holds 1–3 windows. A window can be stacked into a neighbouring column or popped out into a new one. Opening a window never shrinks the others; instead, the strip scrolls to keep the focused window in view.

It is built for one person and one setup first (§9), and may be open-sourced later.

### 1.1 Goals for v1

- A scrolling strip with columns of 1–3 windows: stack, pop, reorder.
- Virtual workspaces 1–9 with instant switching and send-to-workspace.
- Several displays at once, in any arrangement and with nothing to configure. Docking and undocking keep the workspace you're on in front of you.
- Spring animations for scrolling, moves, stack and pop.
- A focus border.
- A TOML config file that applies on save: keys, gaps, widths, rules.
- Keyboard first; clicking a window focuses it.
- Never strand a window off-screen, whether exowm quits, crashes or needs a rescue.

### 1.2 Not in v1

- Trackpad gestures. They are the first milestone after v1.
- Tabbed columns (§3.9): moved to v2 on 2026-09-29.
- Configured minimum sizes, and minimum heights. Minimum widths are learned automatically (D11); a window that refuses a height keeps its own, even if it overlaps a neighbour (v2).
- Any layout other than the strip (no BSP, no grid).
- Managing native macOS Spaces, or anything that needs SIP disabled.
- GUI settings, overview, dimming, minimap, IPC/CLI.
- Intel Macs, macOS older than 26, the App Store.

### 1.3 Decisions so far

| # | Topic | Decision | Why |
|---|---|---|---|
| D1 | Licence | GPL-2.0-only | Lets us copy code from OmniWM; personal use first |
| D2 | Stack | Swift 6, SwiftPM, macOS 26+, Apple Silicon | Direct access to AppKit, Accessibility and SkyLight; same stack as OmniWM |
| D3 | Layout | Scrolling strip only | Keeps the core small |
| D4 | Workspaces | Virtual, managed by exowm | Instant switching; sending windows between workspaces works with SIP on; matches today's OmniWM workflow |
| D5 | Config | TOML file with live reload | Cheap to build, good for tinkering |
| D6 | v1 extras | Animations, focus border | Chosen 2026-09-28; tabbed columns moved to v2 on 2026-09-29; trackpad scrolling comes after v1 |
| D7 | Column size | 1–3 windows | The core idea |
| D8 | Reuse | Own model, layout and Accessibility layer; copy standalone files from OmniWM | OmniWM's engine is tied into its event pipeline and too big to extract |
| D9 | Displays | Several at once, in any arrangement (§3.11) | Changed on 2026-09-30: the laptop is now also used open, below an external monitor. Was: one at a time, clamshell when docked |
| D10 | Details | Defaults accepted for Q1–Q14 (2026-09-28) | See §13 |
| D11 | Minimum window sizes | v1 learns minimum widths automatically: a column is never narrower than its windows. Configured sizes and minimum heights are v2 | Apps that refused a narrow preset overlapped their neighbours in M1 testing (2026-09-28) |
| D12 | Workspaces and displays | Each display has its own range of workspaces, shared out left to right (§3.11) | Changed on 2026-10-22: apps belong on a given display (the editor on the left, the browser on the right). Was: workspaces belonged to no display and moved between them with ⌥⇧D |

---

## 2. Vocabulary

| Term | Meaning |
|---|---|
| Display | The screen exowm manages: the LG when docked, the built-in screen when mobile. |
| Workspace | A named set of windows ("1"–"9"). The display shows one workspace at a time; hidden workspaces keep their layout. |
| Strip | A workspace's ordered row of columns, endless to the right. |
| Column | One slot in the strip: 1–3 windows sharing one width. |
| Stack | A column with 2–3 windows, split vertically. |
| Tabbed column | A column showing one window at full height, with the others behind tabs (v2). |
| Viewport | The part of the strip the display shows, set by a scroll offset. |
| Parked | Moved off-screen, leaving a 1-pt sliver at the screen's left or right edge. This applies to windows outside the viewport, on hidden workspaces, or in background tabs. macOS doesn't allow windows fully off-screen. |
| Tiled | Placed in the strip by exowm. |
| Floating | Tracked by exowm (it belongs to a workspace) but not placed: dialogs, panels, and apps a rule marks as floating. |
| Rule | A config entry that matches windows by app, title or role and sets float, workspace or width. |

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

Columns A–E form the strip. B is a 2-stack, C a single wide window, D a full 3-stack. A and E lie outside the viewport, so they are parked: macOS actually shows a 1-pt sliver of each at the left and right screen edges.

### 3.2 Invariants

These are checked after every state change in debug builds; a violation is a bug.

- Every tiled window is in exactly one column of exactly one workspace.
- Every column holds 1 to `max_windows_per_column` (3) windows. A column that becomes empty is removed at once.
- A workspace's selection points at one of its windows. It is empty only when the workspace is.
- A tabbed column (v2) has exactly one active window.
- The display shows exactly one workspace.
- A floating window belongs to exactly one workspace and is in no column.

### 3.3 Widths and heights

- **Column width** is a proportion *p* of the display's working width *W*, with gap *g*: `width(p) = p·(W − g) − g`. With this formula, *n* columns of 1/*n* fill the screen exactly, with gaps between them and at both edges. Outer gaps are added on top.
- **Width presets** are 1/3, 1/2 and 2/3, taken from today's OmniWM config. You can cycle forwards and backwards, nudge ±10 %, or toggle full width. New columns start at 1/2.
- **Window heights** inside a column follow weights, equal by default. Nudging the focused window moves its share of the column's height by 10 points, keeping it between 10 % and 90 %, and the other windows keep their proportions. "Reset height" returns one window to the default weight, and "balance" evens out the whole column. The split is plain arithmetic: the column's height minus the gaps, shared out by weight.
- **Minimum widths are learned.** Some apps have a built-in minimum and refuse to shrink below it. When a window stays more than 16 pt wider than asked (smaller differences are apps rounding to their own grid), exowm remembers that width and makes the column at least that wide. The columns after it move over instead of being overlapped. Minimum heights and configured sizes are v2.

### 3.4 Viewport and scrolling

- Each workspace keeps its own scroll offset.
- When focus changes, the strip scrolls just enough to show the focused column fully, plus its gap (`reveal = "minimal"`, OmniWM's `centerFocusedColumn = "never"`). With `reveal = "center"` it always centres the column instead.
- It never shows empty space past either end of the strip, except while ⌥C centres a column (§3.12).
- A strip narrower than the display is left-aligned.
- A workspace with a single window fills the working area (`single_window = "fill"`, from OmniWM's `singleWindowFit`).
- Focus wraps from the last column to the first and back (OmniWM's `infiniteLoop = true`).
- **Circular strip** (`circular = true`, the default since 2026-11-12; `false` brings back the old way): wrapping focus on a long strip used to rewind it, scrolling all the way back to the start. A strip wider than the screen can be a ring instead: past the last column comes the first, after a gap like any other, so going right keeps scrolling right. There is no end to stop at; the strip scrolls the shorter way round, and the seam sits opposite the screen, so the columns after the ones on screen wait on the right and those before them on the left. A column that crossed the seam glides in from the side it's on now. A strip that fits on screen never scrolls, so it stays as it is. Focus always wraps on a ring.

### 3.5 Focus

- Each workspace remembers its selected window. That window is the macOS key window.
- **Focus started by exowm** (a hotkey): select the window, scroll it into view, then focus exactly that window through a private API, so the app's other windows don't all jump forward. macOS reports the focus change back; exowm recognises it as an echo of its own action (§6.5).
- **Focus started by the user** (a click, ⌘-Tab, an app raising a window, a new window): exowm follows. It selects that window, switches its workspace in if it was hidden, and scrolls it into view.
- Up/down moves within a column, stopping at its ends. In a tabbed column (v2) it switches tabs.
- Each column remembers the window last focused in it, and focus coming from another column lands there.
- Closing the focused window focuses the previously focused window in the same workspace, falling back to the neighbouring column.
- Focus follows mouse is off, as today in OmniWM.

### 3.6 Window lifecycle

| Event | Behaviour |
|---|---|
| New window | If eligible and no rule says otherwise: new column right of the selected column, at the default width, focused and scrolled into view. A rule can send it to another workspace, where it is parked. |
| Eligibility | See *Which windows exowm manages* below. |
| Close | The window leaves its column, an empty column is removed, and the strip closes the gap. Accessibility only reports a window destroyed once its app frees it, seconds later or never, so exowm also asks the window server which windows are on screen several times a second: a window that leaves the screen goes within half a second. |
| Minimise | The window leaves the strip, and exowm remembers its place (its column's other windows and its spot among them, and the windows either side). When restored, it goes back there on its own workspace, and that workspace is shown: into its old column if one of its windows is still there and it has room, else between its old neighbours, else as a new column. |
| App hidden (⌘H) | Its windows leave the layout, their places noted together so they come back in order; unhiding puts them back there. |
| Native fullscreen | Left to macOS (the window lives on its own Space). It leaves the strip, and goes back to its place on exit. A window as big as a whole display, an app's own full screen, is left alone the same way. While a full-screen Space shows, windows Accessibility doesn't list stay (it only lists the current Space's). |
| Maximise (exowm) | Replaced by presentation mode (⌥V, §3.12): with `presentation_width = 1` the window covers the working area, and the others park. |
| Moved by the mouse | A tiled window dragged by the user snaps back to its slot. Dragging to reorder may come later. |
| App quits | All its windows leave. exowm hears it from NSWorkspace and from the app's own `isTerminated` flag. An app that stops answering a rescan is checked for being gone, and every minute any window the window server no longer has is dropped: Phone quit without NSWorkspace saying so. Their places wait for the app to start again: windows it opens within a minute of starting go back to them, matched by title, then in order. |
| Window recreated | Ghostty and browsers sometimes destroy and recreate a window. If a new one of the same app appears within 1.5 s, it takes the old one's place. |
| Hidden by its app | Some apps hide a window instead of closing it. One that goes off screen while the rest of its display shows leaves, and comes back to its place when shown again. |
| exowm or the Mac restarts | The saved layout keeps each window's app and title. Windows whose app restarted meanwhile are recognised by app and title, then in order, and get their places back; an app that starts later gets its windows' places back as it opens them. |
| Sleep and wake | Once things settle, every window gets its frame again: displays going off and on can move them. |

**Which windows exowm manages.** The checks run in this order:

1. **Not on the window server's normal level (0): ignored.** This covers always-on-top windows (picture-in-picture video, meeting controls, floating palettes, apps set to "keep on top"), which stay visible on every workspace, and desktop or menu-bar windows. The level comes from the window server itself, in one call for all windows. So it doesn't depend on how each app describes its windows, and a slow app can't delay it.
2. **Not role `AXWindow`, minimised, or in native fullscreen: ignored.**
3. **Owned by an app without a Dock icon: ignored.** Examples: Notification Centre, menu-bar utilities, other window managers' overlays.
4. **Not on screen: ignored until it is.** An app can make a window it never shows (Phone, launched in the background, did), which would otherwise be an empty column. A new window that isn't showing yet is looked at again for about a second. A window already managed that a rescan finds off screen stays if its display is showing another Space (a full-screen one, say); if the rest of its display shows, its app hid it, and it leaves remembering its place. Parked windows count as on screen.
5. **Not subrole `AXStandardWindow`, or not resizable: floats.** Examples: dialogs, panels, fixed-size windows. Some apps describe their windows the wrong way round, so what a window can do settles it: a "dialog" that can go full screen is a main window, and a "standard window" that can neither go full screen nor minimize is a dialog. JetBrains IDEs do both: IntelliJ's main windows say AXDialog, and its Run/Debug Configurations dialog says AXStandardWindow (2026-10-05).
6. **Everything else is tiled.** Rules (M3) can override any of this.

### 3.7 Stack, pop and move

- **Stack left/right:** the focused window moves to the bottom of the neighbouring column, even if it was already in a stack. This is refused if that column already has 3 windows: the focus border blinks (macOS beeps if no border is showing). The window's old column is removed if it becomes empty.
- **Pop left/right:** only works when the focused window shares its column. It moves into a new column inserted on that side, with the old column's width.
- **Move left/right:** niri's "consume or expel", which OmniWM does on ⌥⇧←/→. It pops if the window is in a stack and stacks if it's alone. Moving a stacked window into the neighbouring stack therefore takes two presses; the explicit stack keys do it in one.
- **Move up/down:** swaps the window with its neighbour in the column.
- **Move column left/right:** swaps whole columns.
- Focus always follows the moved window. The moved window gets the default height weight; the others keep theirs.

### 3.8 Floating windows and rules

- Floating windows keep whatever frame they have. exowm only parks and unparks them with their workspace.
- A command toggles the focused window between tiled and floating (unbound by default; bind it in the config).
- ⌥⇧R raises all floating windows of the workspace, as in OmniWM.
- Rules match on `bundle_id`, `app` (the app's name), `title` (a regular expression), `role` and `subrole`; every criterion a rule gives must match. They can set `float`, `width` and, from M4, `workspace`.
- All matching rules apply in file order, and later ones win. `float = true` leaves a window alone; `float = false` tiles a window exowm would float, but windows exowm ignores stay ignored.
- Rules apply when a window appears, and to every window again whenever the rules change. They start from today's OmniWM rules: Ghostty and Finder float. **List Windows** shows each window's bundle ID, for writing them.

### 3.9 Tabbed columns (v2)

Moved to v2 on 2026-09-29, to finish the rest of v1 first. The design stays here for then.

- ⌥T toggles a column between stacked and tabbed.
- In tabbed mode the active window gets the full column height minus a tab bar (24 pt); the other windows are parked.
- The tab bar is an exowm overlay across the top of the column. It shows each tab's app icon and title, highlights the active one, and switches tabs on click. Titles stay current through Accessibility title-changed notifications.
- Stack and pop work as usual; stacking into a tabbed column adds a tab. The 3-window cap applies to tabbed columns too.

### 3.10 Workspaces

- There are nine workspaces, "1"–"9", shared by every display (§3.11), with optional labels (today's ❤️ on 6 and 🚀 on 7). `[workspaces] count` limits how many of them the keys and menu offer.
- **Switch** (⌥1–9): the target workspace replaces the one on the focused display, whose windows park; or, if it's already on another display, focus goes there (§3.11). Switching is instant in v1; an animated slide may come later.
- **Send** (⌥⇧1–9): the focused window leaves its column and becomes a new column right of the target workspace's selection, as wide as its old column. You go along: the target workspace shows on its display, the window focused there (since 2026-11-18; `[workspaces] follow = false` keeps focus on the current workspace instead, the window parked if its new workspace is hidden). A focused floating window moves the same way. Moving a column or a window within a workspace already keeps it focused, and so does sending it to the next display (⌥⇧D).
- ⌃⌥Tab goes back and forth between the last two workspaces; ⌥⌘→ goes to the next one. "Previous workspace" has no key by default, which keeps ⌥⌘← for browsers' "previous tab".
- **Floating windows** belong to the workspace they appeared on. They park with it and come back exactly where they were.
- **Following focus:** focus landing on a hidden workspace's window (a click, ⌘-Tab, the Dock) shows that workspace. For a second after exowm switches, focus reports from windows that just parked are ignored, so it can't bounce back.
- A window that leaves because it was minimized or its app was hidden comes back to its own workspace. A rule can start an app on a given workspace (`workspace = 6`).
- A menu-bar item shows the focused display's workspace (its label, or its number), with a submenu listing every workspace and its windows.
- exowm manages each display's current native Space. Windows on other native Spaces are ignored until their Space becomes current.

### 3.11 Displays

Changed on 2026-09-30 (D9): several displays at once, in any arrangement, like the laptop open below an external monitor, or the LG alone with the lid closed. Changed again on 2026-10-22 (D12): each display has its own workspaces, so an app with its own workspace always comes back on the same display (the editor on the left, the browser on the right). There is nothing to configure.

- **Each display has its own range of workspaces.** The workspaces the keys offer are shared out in order, left to right then top to bottom: with two displays, the left one has 1–4 and the right one 5–9; with three, 1–3, 4–6 and 7–9. The last display takes the spare one, and any workspaces beyond the keys'. Alone, a display has them all. Each display shows one of its own. The display holding the focused window is the *focused display*: keys act on its workspace, and new windows join it.
- **⌥1–9:** the workspace shows on its own display, replacing that display's workspace, and focus goes there. Sending a window to a workspace (⌥⇧1–9) sends it to that workspace's display.
- **⌥D** focuses the next display, left to right then top to bottom, on its workspace's selected window. **⌥⇧D** sends the focused window to the workspace on the next display, and focus follows it. The window jumps rather than glides, which would cross both displays. (⌥\` was the first idea, but AltTab's "windows of this app" switcher takes it.) Moving a whole workspace to another display (⌥⇧D in 1.0–1.1) went with D12: a workspace's display is fixed.
- **Next and previous workspace** stay within the focused display's range, wrapping.
- **Arrows stay on their display:** ⌥← and ⌥→ wrap within its strip and never jump to another screen.
- **A display connects or disconnects:** the ranges are shared out again. Each display shows the workspace of its range used last, and the one you're working on stays in front of you, on its own display. So unplugging and plugging back in returns the desk to how it was, and a display seen for the first time shows the first of its range unless one of them was used. Which workspaces were used last is saved, so a restart comes back the same way.
- **Docking** needs no special case. Plug the LG in with the lid open, and the right half of the workspaces moves onto it; close the lid, and they all come back to the LG alone. Undocking works the same way.
- **Bursts:** docking, the lid, and sleep and wake all produce bursts of display changes. exowm waits until they settle (about a second without changes), then lays out every visible workspace for its display. Widths are proportions, so columns scale with the screen. Floating windows go along with their workspace.
- **Parking never lands on another display** (§5): hidden workspaces park on the main display, at an edge no other display touches, and a column that would spill onto a neighbouring display is parked instead of shown in part.
- **The menu bar:** macOS puts the same status item on every display's menu bar, so it can't show each display its own number. It shows every display's workspace instead, left to right like the displays (`2 · 7`), the focused display's brighter. The Workspaces submenu has a section per display and marks the ones on screen.

### 3.12 Centring and presentation

Added on 2026-09-30 from dog-fooding. Both are moments, not layout: the window never leaves its column, and neither is saved across exowm restarts.

- **Centre (⌥C)** scrolls so the focused column sits in the middle of the screen, even when that leaves empty space before the first column or after the last. ⌥C again scrolls back to where the view was.
  - Focusing another column ends it (by key, click or ⌘-Tab), and scrolling carries on normally from there.
  - Moving within the column, moving the column, or stacking and popping keep it: the focused column stays in the middle.
  - A column wider than the screen shows its left edge, as usual.
- **Presentation (⌥V)** shows the focused window alone in the middle of the screen, full height and `presentation_width` wide (⅔ by default).
  - Every other window of the workspace parks at the edge on its own side, floating ones included; floating windows that open meanwhile, like a dialog of the presented window, show.
  - ⌥V again, and everything glides back: the window returns to its column, stack included.
  - Any other key ends it first, then does its job: ⌥→ ends it and focuses the next column. Switching workspaces keeps it for when you come back.
  - Focus landing on another tiled window of the workspace ends it, and so does ⌘-Tab to a floating window it hid, or a new window. Focus moving to a floating window that shows, like that dialog, doesn't.
  - The focus border hides while presenting: a window shown alone needs no marking.
  - With a floating window focused, ⌥V beeps.
  - Hidden windows leave their 1-pt slivers at the screen edges (§7).


### 3.13 Workspace switcher

Added after 1.0 (2026-09-30). ⌥W shows every workspace at a glance, like ⌘-Tab does apps.

- **Hold-and-release:** hold ⌥ and tap W: a row of cards appears in the middle of the focused display, one per workspace the keys offer. The workspace shown before this one is picked, so a quick tap and release goes back and forth. More taps of W (⇧W goes back) or ⌥← / ⌥→ move along; letting go of ⌥ switches. ⌥1–9 goes straight to a workspace, Esc cancels, Return switches, and a click on a card switches to it.
- **Cards are miniatures**, drawn from exowm's own layout rather than screenshots: each workspace's columns at their proportions, stacks split the same way, each window as its app's icon, and the part of a long strip that's on screen outlined. Underneath: the number and label, and "here", the display showing it, "empty", or how many windows it has. Screenshots would need the Screen Recording permission, which macOS asks about again every so often, and parked windows mostly stop drawing, so they'd be stale.
- Picking a workspace on another display goes there, like ⌥N (§3.11).
- The switcher never takes keyboard focus from the window in use: exowm's own keys drive it, and it notices ⌥ being let go by watching the modifier keys.

### 3.14 Full-width mode

Added on 2026-10-30, for small, low-resolution displays (the office's), where half a screen is too narrow to work in. ⌃⌥F shows every column of the focused display full width, and again gives each its own width back.

- **A way of showing, not a resize:** columns keep their own widths; the layout just draws each one full width while the mode is on, so turning it off puts every width back exactly. New windows get their usual width too, ready for when it's off. Stacks stay stacked.
- **It belongs to the display:** every workspace on it (its range, §3.11) shows full width, and the display remembers it, across restarts and unplugging: turn it on once on the office display, and it's on whenever that display is plugged in, while the LG keeps its widths.
- The width keys (⌥. ⌥, ⌥= ⌥- ⌥⇧F) turn it off first, then change the width: a width you can't see change would be confusing.

### 3.15 Column switcher

Added on 2026-10-30. ⌥Tab goes along the columns of the workspace you're on, like the ⌥W switcher does workspaces (§3.13), and works the same way: hold ⌥, tap Tab to move on (⇧Tab back, or ⌥← / ⌥→), let go to go there; Esc cancels, Return or a click goes.

- **Strip order:** the cards are the columns left to right, starting on the next one along (the previous one with ⇧). Most recently used order was the other option; ⌥← and ⌥→ cover the strip one step at a time, and the switcher shows it all at once.
- **Floating windows** come after the columns, one card each (§3.17).
- **One card per column:** its windows stacked as their apps' icons, the title of the one that last had focus, and its apps. Going to a column focuses that window, as ⌥← and ⌥→ do.
- **No screenshots,** for the same reasons as the workspace switcher: the Screen Recording permission, and parked windows that stop drawing.

### 3.16 Rebalancing

Added on 2026-11-13. Half of a small display is too narrow to work in (848 pt on the laptop, with 8-pt gaps), while half the LG (3008 pt) is fine. ⌃⌥B gives every workspace's columns new widths for the display they're on, and again, before any width changes otherwise, gives the old ones back. Full-width mode (§3.14) ends, to show them.

Each column's width comes from, in order:

1. **A rule's width** for one of its windows, as it is: you set it on purpose.
2. **The width last chosen for its app** with the width keys (⌥. ⌥, ⌥= ⌥-), which exowm remembers in points, by bundle ID, across restarts. Points rather than a proportion, so the same choice suits any display: it's taken up to the narrowest preset at least that wide.
3. **The default width,** taken up through the presets to at least `comfortable_width` (1200 pt), and to full width if no preset is that wide: half on the LG, full width on the laptop.

Columns that together come short of the screen then widen in proportion to fill it: a lone column goes full width, a third and a half become 40 % and 60 %. More than fit just scroll, round the ring (§3.4).

### 3.17 Floating windows

Added on 2026-11-13. Focusing a tiled window brings its app forward, so a floating window (Finder, say) ends up behind the strip after a trip along it, out of reach of the mouse. exowm can't keep another app's window above the others: window levels belong to each app, and changing them takes System Integrity Protection off, as yabai does. So floating windows stay one key away instead, neither always in front nor lost behind:

- **⌥Tab lists them** after the columns (§3.15), one card each, marked "floating", the one focused least recently first. Picking one brings it to the front with focus.
- **⌥F brings the workspace's floating windows to the front** in a staircase: each keeps its size, the group in the middle of the screen, each one 36 pt right and down from the one before, so none hides another. They come forward one after another, 80 ms apart, the one focused last on top with focus; all at once, which app's window ended up on top was down to chance. From one of them, ⌥F tucks them all away instead, parked at the edge like a hidden workspace's windows, and focus goes back to the strip; ⌥F again, or bringing one's app forward (⌘-Tab, the Dock), brings them back. Tucked windows stay tucked across workspace switches.
- **⌥T floats the focused window or tiles it:** a tiled window leaves the strip and floats in the middle of the screen, at 60 % by 70 % of it, a step on from the workspace's other floating windows; a floating one joins the strip as a new column, at its rule's width or the default. exowm keeps to that choice while the window is around, whatever its rules or type say ("floated with ⌥T" in the window list).

---

## 4. Commands and default keys

The defaults copy today's OmniWM bindings (muscle memory), plus ChainYourMac-style stack and pop. Every key can be rebound in the config; commands shown with "—" have no default key. In config.toml each command has a name: `focus.left`, `move.up`, `stack.right`, `pop.left`, `column.left`, `width.next`, `width.grow`, `width.full`, `height.balance` and so on. The starter file lists every one with its default key. Commands arrive with their milestones, and only implemented ones have names.

**The modifier** (added on 2026-11-20): on many keyboard layouts ⌥ with a letter or digit types a character (⌥L is @ on a German Mac keyboard, ⌥5 and ⌥6 are brackets), which exowm's keys would take away. `[keys] modifier = "ctrl+opt"`, also on the settings window's Keys tab, makes every default key use ⌃⌥ instead of ⌥; defaults that already add ⌃ or ⌘ to ⌥ (⌃⌥Tab, ⌥⌘→) take ⌃⌥⌘, so no two collide. Keys set by hand stay as written. ⌃⌥ is also VoiceOver's modifier, which only matters with VoiceOver on.

| Command | Default key | Notes |
|---|---|---|
| Focus left / right | ⌥← / ⌥→ | Wraps at the ends |
| Focus up / down | ⌥↑ / ⌥↓ | Within the column; switches tabs in a tabbed column (v2) |
| Focus previous window | ⌥Tab | |
| Focus first / last column | ⌥Home / ⌥End | |
| Focus column 1–9 | ⌃⌥1–9 | |
| Move window left / right | ⌥⇧← / ⌥⇧→ | Stacks if alone, pops if stacked |
| Move window up / down | ⌥⇧↑ / ⌥⇧↓ | Reorders inside the column |
| Stack into left / right column | ⌥[ / ⌥] | Replaces OmniWM's resize on these keys |
| Pop out left / right | ⌥⇧[ / ⌥⇧] | |
| Move column left / right | ⌃⌥⇧← / ⌃⌥⇧→ | |
| Move column to first / last | ⌃⌥Home / ⌃⌥End | |
| Next / previous width preset | ⌥. / ⌥, | |
| Column width ±10 % | ⌥= / ⌥- | |
| Toggle full width | ⌥⇧F | |
| Window height ±10 % | ⌥⇧= / ⌥⇧- | |
| Reset window height | ⌃⌥R | |
| Balance sizes | ⌥⇧B | |
| Centre column | ⌥C | Again to scroll back (§3.12); ChainYourMac uses ⌥C too |
| Present window | ⌥V | Alone in the middle; again to put everything back (§3.12) |
| Focus next display | ⌥D | On its workspace's selected window (§3.11) |
| Move workspace to next display | ⌥⇧D | The two displays swap workspaces; focus goes along |
| Send window to next display | — | Focus follows it |
| Workspace switcher | ⌥W (⌥⇧W backwards) | Hold ⌥, tap to move on, let go to switch (§3.13) |
| Column switcher | ⌥Tab (⌥⇧Tab backwards) | The workspace's columns in strip order; hold ⌥, tap to move on, let go to go there (§3.15) |
| Float or tile | ⌥T | The focused window leaves the strip and floats, or joins it (§3.17) |
| Floating windows | ⌥F | The workspace's floating windows to the front; from one of them, tucked away (§3.17) |
| Rebalance | ⌃⌥B | New widths for every workspace's columns; again to undo (§3.16) |
| Full-width mode | ⌃⌥F | Every column of the focused display full width, or their own widths again; remembered per display (§3.14) |
| Toggle tabbed | ⌥T | v2 |
| Toggle floating | — | |
| Raise floating windows | ⌥⇧R | |
| Switch to workspace 1–9 | ⌥1–9 | |
| Send window to workspace 1–9 | ⌥⇧1–9 | |
| Back and forth | ⌃⌥Tab | The workspace shown before this one |
| Next workspace | ⌥⌘→ | Wraps from the last to the first |
| Previous workspace | — | Keeps ⌥⌘← free for browsers' "previous tab" |
| Rescue all windows | Menu item | Pause does it: every window fully on screen, including strip columns partly past the edge. Quit does too. Resuming starts afresh from the saved layout, forgetting what had focus. SIGUSR2 toggles Pause from a shell |

Hotkeys use Carbon `RegisterEventHotKey`, like OmniWM. It needs no extra permission, and Option-only combinations work with it on your macOS 27 (your OmniWM bindings use it today).

---

## 5. Layout algorithm

`layout(workspace, display, config) → LayoutResult` is a pure function in ExoCore.

**Inputs:** the workspace (columns, selection, scroll offset *v*), the display's working area *A* (its visible frame minus outer gaps) and the gap *g*.

1. **Widths.** *wᵢ* = width(*pᵢ*), capped at *A*.width − 2*g*, then raised to the widest learned minimum width among the column's windows.
2. **Strip positions.** *s₀* = 0 and *sᵢ₊₁* = *sᵢ* + *wᵢ* + *g*. Column *i*'s left edge on screen is *xᵢ* = *A*.minX + *g* + *sᵢ* − *v*.
3. **Reveal (minimal).** If *x*sel < *A*.minX + *g*, decrease *v* by the difference. If *x*sel + *w*sel > *A*.maxX − *g*, increase *v* by the overflow. If the whole strip fits on screen, *v* = 0. A column centred with ⌥C gets *v* = *s*sel + *w*sel/2 − (*A*.width − 2*g*)/2, even below 0 or past the end of the strip (§3.12).
4. **Heights.**
   - In a normal column with *k* windows, *H* = *A*.height − (*k* + 1)·*g* is shared out by weight. Windows stack from the top with *g* between them.
   - In a tabbed column (v2), the active window gets *A*.height − 2*g* − `tab_bar_height` and starts below the tab bar.
5. **Parking.** A window whose frame misses *A* entirely gets a parked frame instead.
   - The parked frame keeps the same y, with x = *A*.minX − width + 1 (left edge) or x = *A*.maxX − 1 (right edge).
   - It goes on the side where its column lies relative to the viewport, unless the parked window would then overlap another display: it takes the opposite edge (OmniWM's `SideHiding` does the same), and the bottom-right corner if both overlap.
   - With another display on one side, a column that would spill onto it is parked rather than shown in part: macOS doesn't clip windows to a display.
   - Hidden workspaces park the same way, on the main display, and so will background tabs (v2).
6. **Special cases.** A lone window gets *A* inset by *g* when `single_window = "fill"`. A presented window (§3.12) gets `presentation_width`, full height, centred in *A*; every other window of its workspace is pushed off the screen on its side, and parks.
7. **Output.** A target frame and a parked flag per window, plus overlay geometry (border rectangle; tab bars in v2).

**Worked example.** Take the LG (*A* = 3008 × 1662, *g* = 16).
- Two 1/2 columns are 1480 pt wide each, at x = 16 and x = 1512.
- A third, 1/3-width column (981.3 pt) would start at x = 3008. It is fully off-screen, so it is parked at the right edge.
- Focusing that third column increases *v* by 997.3 pt. The first column then ends at x = 498.7: it is two-thirds off-screen, which macOS allows as long as part of the window stays visible.

---

## 6. Architecture

### 6.1 Package layout

```
exowm/
├── Package.swift
├── Sources/
│   ├── ExoCore/     pure Swift, no AppKit: model, commands, layout, springs
│   ├── ExoMac/      macOS glue: Accessibility, SkyLight, displays, hotkeys, overlays, config I/O
│   └── exowm/       the app: menu-bar agent, controller, animation loop
├── Tests/ExoCoreTests/
├── Scripts/         build, bundle, sign and install the dev app (adapted from OmniWM)
├── Resources/       Info.plist (LSUIElement), icons
└── DESIGN.md · LICENSE · NOTICE
```

**Rule:** ExoCore never imports AppKit or ApplicationServices. That way the whole model and layout can be tested without a GUI session or permissions.

### 6.2 Runtime pipeline

```
inputs: hotkeys · AX notifications · NSWorkspace · display changes · config file · rescan timer
  │
  ▼
1. Event queue ...... main actor; ordered; bursts coalesced
2. Controller ....... event → command(s); drops echoes of exowm's own writes and focus changes
3. ExoCore.apply .... (state, command) → state                        [pure, unit-tested]
4. ExoCore.layout ... state + display → target frames + overlays      [pure, unit-tested]
5. Animator ......... display-link springs moving windows along the strip to their targets
6. Writers .......... per-app AX queues: positions every frame · sizes, raise, focus as needed
7. Overlays ......... focus border, menu-bar item (tab bars in v2)
  │
  └─▶ every write triggers AX notifications ("echoes") → back to 1, recognised in 2
```

This is a lighter version of OmniWM's pipeline (intake, world, effector, surface) that keeps its three rules:

- **One writer.** Every model change happens on the main actor, through ExoCore functions.
- **Pure model.** `(state, command) → state`: easy to test, log and replay.
- **Derived effects.** Frames and overlays are always computed from state, never patched by hand.

### 6.3 Threads

- **Main actor:** events, model, layout, animation ticks, overlays.
- **One serial queue per app:** that app's window enumeration and writes. Accessibility observers deliver their notifications on the main run loop.
  - A hung app only stalls its own queue.
  - Accessibility calls get a short timeout (`AXUIElementSetMessagingTimeout`, 1 s).
- **Latest wins:** each window has a one-slot mailbox for pending writes. A new target replaces one that hasn't been sent yet, so a slow app lags behind instead of piling up a queue. During animations, a slow app skips frames instead of falling behind.

### 6.4 Talking to macOS

**Public APIs**

- **Accessibility** (`AXUIElement`, `AXObserver`):
  - Read each window's role, subrole, title, frame, minimised state and fullscreen state.
  - Set size and position, and raise windows.
  - Notifications: window created, destroyed, moved, resized, title changed, minimised or restored, focused window changed.
- **`NSWorkspace`:** app launched, terminated, activated, hidden, unhidden; active Space changed; sleep and wake.
- **`NSScreen`:** frames, visible frames, display links, display changes.
- **Core Graphics window list** (`CGWindowListCopyWindowInfo`): every window's level, owner and bounds in one call, straight from the window server. It needs no permission; only titles would need Screen Recording, and exowm reads titles through Accessibility.
- **Carbon `RegisterEventHotKey`:** global hotkeys.

**Private APIs.** These are copied from OmniWM's `PrivateAPIs.swift` and SkyLight wrappers. Every call gets a safe fallback, and since 2026-11-20 every one is looked up at run time (`dlsym`) rather than linked: linked, a function a macOS update removed would stop exowm from starting at all, with nothing to tell the user why.

- **`_AXUIElementGetWindow`:** gets a window's ID from its Accessibility element. Without it exowm can't tell windows apart, so it stays paused, saying this version of macOS isn't supported yet.
- **`_SLPSSetFrontProcessWithOptions` + `SLPSPostEventRecordTo`** (with `GetProcessForPID`): focus exactly one window without bringing all of its app's windows forward. Without them, exowm activates the app and makes the window its main one, then raises it: less precise with several windows of one app.
- **SkyLight window list and Space layout** (`SLSCopyManagedDisplaySpaces`, `SLSCopySpacesForWindows`).
- **SkyLight batch moves** (`SLSTransactionMoveWindowWithGroup`, `SLSMoveWindow`): **not used**.
  - OmniWM moves window positions this way instead of asking each app through Accessibility (`AXManager+FrameVisibility.swift` → `batchMoveWindows`).
  - The M5 spike found that exowm can't move other apps' windows this way: `SLSMoveWindow` returns error 1000, and transaction moves are silently ignored.
  - It didn't matter: Accessibility moves took 0.2–1.6 ms on average (Firefox 0.2–0.3, Claude 0.3, VS Code 0.5, Ghostty 1.6), at worst about 8 ms. That leaves time to spare in a 60 or 120 Hz frame.
- **SkyLight window query** (`SLSWindowQueryWindows`, `SLSWindowIteratorGetResolvedCornerRadii`): how rounded the window server draws a window's corners, for the focus border (§6.7). It is looked up at run time; without it the border assumes 16 pt.
- **`SLSTransactionOrderWindow`:** not needed. AppKit's public `NSWindow.order(_:relativeTo:)` accepts another app's window number, which keeps the focus border right below its window.

### 6.5 Writing frames and ignoring echoes

- **Memory:** for each window, the frame writer remembers the target, the last written frame and the last observed frame.
- **Skipping:** writes within 0.5 pt of the last written frame are skipped.
- **Order:** position, then size, then read back. Moving first lets the new size fit where the window is going (Firefox shrinks a window that would run off the bottom of the screen). If the window still isn't right, one more position–size–position pass, Rectangle's order, catches apps that shift themselves while resizing.
- **Verifying:** apps round sizes (terminal cell grids) or refuse them (built-in minimum sizes). Differences up to 16 pt are accepted. A window that stays wider than asked teaches exowm its minimum width (§3.3), but only if it's still wider half a second later, and again after exowm asks once more: apps can be slow to resize, like one that just moved to another display, and a slow app once got its LG width learned as a minimum on the laptop. The width keys forget a column's learned minimums and try again, so a wrong one never sticks. Other refusals are left alone (v2).
- **Chromium and Electron apps** may turn on `AXEnhancedUserInterface`, which makes their windows animate when moved. exowm switches it off around writes, a known trick from Rectangle and yabai. Checking it costs a round trip, so animation steps rely on what the app's last resize found.
- **Animation steps** only set the position: they aren't read back or reported. A step that arrives while a full frame is still waiting takes that frame's place but keeps its size.
- **Frame echoes:** moved or resized notifications that match a pending or last-written frame come from exowm and are ignored. Anything else means the user or the app moved the window, and exowm puts it back.
- **Focus echoes:** before focusing a window, exowm records an intent (the window plus a deadline of about 0.5 s). A matching focus notification confirms the intent instead of counting as a user action. This is a simplified version of OmniWM's `IntentLedger`.
- **Drift:** some apps move themselves back on-screen. A parked window found away from its parked frame is parked again, like OmniWM's "repair park".

### 6.6 Animation

- **Clock:** a `CADisplayLink` on the fastest display (`NSScreen.displayLink`) at its full rate: 120 Hz on the built-in screen, 60 on the LG, 75 on the ASUS. Windows on a slower display just get steps it doesn't show. Each tick carries the time its frame will be shown, and the springs are sampled for that moment. The clock runs only while something is moving, and is rebuilt after display changes.
- **Motion:** each moving window has a spring for x and one for y (OmniWM's `SpringAnimation`, imported unchanged: critically damped, stiffness 800, which takes about ⅓ s). A new command during a glide starts from where the window is and keeps its speed, so quick repeated presses blend into one motion. Scrolling is just every target shifting together.
- **Along the strip:** the springs move a window's position on the strip, before parking (`Layout.frames`). Each frame, a window that is entirely off the screen is parked at the edge (`Layout.placement`). So windows entering or leaving the screen move with their neighbours, and stop at the edge.
- **Sizes** change once, at the start, where the window is, because each resize makes the app redo its layout. The window is kept above the bottom of the screen, where Firefox would shrink it. On arrival, the full frame is written and read back, as without animation (§6.5), which is also when minimum widths are learned.
- **What glides:** commands, focus following a click or ⌘-Tab, windows joining or leaving the strip, config changes, and snapping back after a drag. **Instant:** workspace switches (Q12), startup, display changes, and hidden workspaces.
- **Writers:** positions go through the per-app Accessibility queues (SkyLight moves are refused, §6.4). A slow app skips frames rather than falling behind (§6.3).
- **Settings:** `stiffness` (50–5000; higher is faster) and `damping_ratio` (0.1–2; 1 stops without overshooting, lower bounces).
- **Off switch:** with `animation.enabled = false` or macOS Reduce Motion on, windows jump straight to their targets.

### 6.7 Overlays

- **Focus border:** a transparent, click-through, non-activating panel that draws a ring around the focused window.
  - It sits at the normal window level, ordered right below that window (`NSWindow.order(_:relativeTo:)`), so the ring shows in the gap around the window and never covers it. It is tucked back below the window whenever focus changes, in case the window was raised.
  - It follows the animated frame on every tick, and hugs the frame the window really ended up with, which may differ from the target (terminals round to their cell grid).
  - Its corners match the window's: the window server's corner radius (16 pt for ordinary windows on macOS 26), plus the ring's width.
  - It shows only while a tiled window of the shown workspace has focus. It hides in presentation mode (§3.12), for floating and unmanaged windows, for apps with no focused window (clicking the desktop), while a window is dragged until it is back in place, after a Space change until focus is known again, and while exowm is paused.
  - A refused command (stacking into a full column) makes it blink twice; macOS beeps when no ring is showing.
  - 5 pt, #0091FF (today's OmniWM values), set in `[border]`.
- **Tab bars (v2):** one clickable panel per tabbed column, in the space reserved at the column's top.
- **Menu-bar item:** shows the focused display's workspace. Its menu has the workspaces, Pause (which puts every window back on screen, the rescue), Open Config, Reload Config, List Windows, Open at Login and Quit.
- exowm never manages its own windows.

### 6.8 Config

- **File:** `~/.config/exowm/config.toml`, honouring `XDG_CONFIG_HOME`. Dev builds use `~/.config/exowm-dev/`.
- **Live reload:**
  - Watch the directory rather than the file, because editors save by replacing it.
  - Wait 200 ms for writes to settle, then parse, validate and apply everything at once.
  - On error, keep the last good config and show the error in the menu-bar item.
- **Parser:** swift-toml (MIT; the package OmniWM uses).
- **Problems:** a TOML syntax error, or a value of the wrong type, rejects the whole file: exowm keeps the last good config and shows why in the menu. Anything else is skipped with a warning listed in the menu, and the rest applies. That covers an unknown setting, a value out of range, an unknown command, a key it can't read and an unusable rule.
- **Keys:** `"command" = "modifiers+key"`, with ctrl, opt, shift and cmd; `"none"` turns a command's key off. A key set in the config takes precedence over a default that uses the same key.
- **First run:** exowm writes a starter file with every setting at its default, every command with its key, and the two rules.
- **Runtime state** (not config) lives in `~/.local/state/exowm/state.json`: every workspace's layout, floating windows' workspaces and the shown workspace, restored after an exowm restart, and each window's app and title, to recognise windows whose app restarted meanwhile (§3.6). Its format has a version number; M3's single-workspace file is read as workspace 1.

```toml
# ~/.config/exowm/config.toml (applied on save)

[layout]
gap = 16
outer_gap = 0
width_presets = [0.3333, 0.5, 0.6667]
default_width = 0.5
max_windows_per_column = 3
reveal = "minimal"          # "minimal" | "center"
wrap_focus = true
single_window = "fill"      # "fill" | "keep"
presentation_width = 0.6667 # the window ⌥V shows alone
tab_bar_height = 24         # v2, with tabbed columns

[animation]
enabled = true
stiffness = 800
damping_ratio = 1.0

[border]
enabled = true
width = 5
color = "#0091FF"

[workspaces]
count = 9

[workspaces.labels]
"6" = "❤️"
"7" = "🚀"

[keys]
# Overrides only; every command already has a default (§4).
"width.full" = "opt+shift+m"

[[rules]]
bundle_id = "com.mitchellh.ghostty"
float = true

[[rules]]
bundle_id = "com.apple.finder"
float = true
```

### 6.9 Settings window

Added on 2026-10-23. **Settings…** (⌘,) in the menu opens a window with a tab per part of config.toml: Layout, Animation, Border, Workspaces, Keys and Rules. The file stays the source of truth, for sharing and versioning:

- **It edits the file as written** (`ConfigDocument`): each setting is either set or left at its default, and values exowm can't use are kept as they are. A control shows the default while its setting isn't set; the arrow beside a set one puts it back, which comments its line out again.
- **Changes apply live.** A quarter of a second after the last change, the window rewrites config.toml and exowm reloads it, so the gap or the border colour changes on screen while you drag. Git is the undo for bigger changes.
- **The file is rewritten in the starter file's layout:** every setting with its explanation, defaults commented out, set values uncommented, so a change in the window is a one-line change in the file. Hand-written comments and layout don't survive that; when the file has any, the window says so and edits nothing until you allow rewriting (or fix things in the file).
- **Edits elsewhere show up:** when the file changes in an editor, the window follows. A file that doesn't parse can't be edited in the window; it says why and offers to open the file.
- **Keys:** every command under a heading, with a search field. Clicking a shortcut records the next keys pressed with a modifier; escape cancels, delete alone leaves the command without a key, and recording a command's default puts the line back to commented out. exowm's own keys stand aside while recording (until it ends, the window closes or exowm goes to the background), so pressing one of them records it instead of running it. A key two commands share gets a warning on both rows.
- **Rules:** in the file's order, which matters since later rules win; each opens to edit what it matches and what it does, and moves up or down. Text fields are saved on return or when you leave them, not on each keystroke, since a rule change re-applies the rules to every window. **Add rule for a window** lists the apps of the windows exowm manages (from what it already knows: asking every app takes a second or more): a rule for all of an app's windows (its bundle ID), or for one window (its title, as an exact regular expression). A rule's workspace shows which display it's on.
- The window is exowm's own, so exowm doesn't tile it.

### 6.10 Coordinates

exowm uses one coordinate space everywhere: global, with the origin at the top-left of the main display and y pointing down. That is what Accessibility and SkyLight use. `NSScreen` frames (origin at the bottom-left) are converted once, at the ExoMac boundary. Mixing the two up is a classic bug.

---

### 6.11 Starting at login, and after a crash

Added on 2026-11-20. Windows of hidden workspaces sit just past the edge of the screen (§5). Quit and Pause bring them back; a crash or a force quit can't, and to someone who doesn't know the design those windows have vanished until exowm runs again.

- **Open at Login** registers a launch agent bundled in the app (`Contents/Library/LaunchAgents/<bundle ID>.plist`, through `SMAppService.agent`), not the app itself as a login item. launchd starts exowm at login, and again whenever it exits abnormally (`KeepAlive` on unsuccessful exit): the new copy takes the parked windows back into its layout. Quit exits normally, so it stays quit. Before 1.8 Open at Login made the app a login item; that's moved to the agent at launch.
- **launchd's copy is the one that runs:** with Open at Login on, a copy opened any other way (Finder, Spotlight, `make run`) asks launchd to start exowm (`launchctl kickstart`) and quits, so the copy that keeps running is always one launchd restarts. launchd waits 5 seconds between restarts (`ThrottleInterval`), so a crash at startup can't spin.
- **One exowm at a time:** two copies would fight over the windows. Registering the agent starts a copy through launchd at once, and a hand-over overlaps for a moment, so a starting copy gives another up to two seconds to quit, then leaves quietly if it hasn't (exit 0, which launchd doesn't restart).
- launchd's copy runs as `Contents/MacOS/exowm`, without the app's path: `Scripts/dev.sh` asks launchd for it when quitting the running copy.
- Without Open at Login, nothing relaunches exowm after a crash: opening it again brings the windows back.

## 7. macOS pitfalls and how exowm handles them

| Pitfall | exowm's answer | Milestone |
|---|---|---|
| Windows can't be fully off-screen | Park them as a 1-pt sliver at an edge | M1 |
| Apps move themselves back on-screen | Re-park on drift | M4 |
| Slow or hung apps block Accessibility calls | Per-app queues, timeouts, latest-wins mailbox | M1 (queues), M5 (mailbox) |
| SkyLight won't move other apps' windows | Animate with Accessibility: position-only writes every frame, sizes once per change | M5 |
| Window corner radii differ between windows on macOS 26 | Ask the window server for each window's radius; fall back to 16 pt | M6 |
| Apps round or refuse sizes | Accept small differences; learn minimum widths and widen the column; other refusals are left alone (v2) | M1 |
| exowm's own moves and focus changes come back as events | Frame and focus echo filters | M1 |
| Activating an app raises all its windows | Single-window focus through a private API | M1 |
| Apps recreate windows (Ghostty, browsers) | The new window inherits the slot within a grace period | M9 |
| Dialogs, sheets, popovers, panels | Eligibility filter and rules | M1, M3 |
| Apps describe their own windows oddly to Accessibility | Manage only windows on the window server's normal level | M1 |
| Native fullscreen | Hands off; keep the slot | M9 |
| Accessibility only lists windows of the current Space | A window it doesn't list is gone only if the window server doesn't have it either | M9 |
| Windows get shuffled across sleep and wake | Once things settle, every window gets its frame again | M9 |
| Several native Spaces | Manage only the current Space | M4 |
| Docking, lid and sleep/wake changes arrive in bursts | Wait for them to settle, then rescan and redo the layout | M8 |
| Windows move between screens while docking or undocking | Take every window back into the layout once the change settles | M8 |
| A parked window can show on a neighbouring display, since macOS doesn't clip windows to one | Park only at edges no other display touches; park columns that would spill over | M8 |
| Missed notifications | Rescan on triggers and on a slow timer | M1 |
| Apps quit without NSWorkspace saying so (Phone) | Also watch each app's `isTerminated`; a rescan that gets no answer checks the app is still there; every minute, drop windows the window server no longer has | M6 fix |
| Apps make windows they never show (Phone) | Only windows on screen join the strip | M6 fix |
| exowm quits or crashes with windows parked | Unpark everything on quit; on relaunch, take the windows back; Rescue menu item | M1 |
| 1-pt slivers visible or clickable at screen edges | Accept in v1; OmniWM-style edge masks later | After v1 |
| Accessibility permission lost on every rebuild | Stable signing identity | M0 |
| Another window manager running | Pause while a tiling manager runs (OmniWM, AeroSpace, Amethyst, yabai) and resume when it quits. Only warn for Rectangle and Rectangle Pro: they move a window only when asked, and exowm puts it back | M0, M1 |

---

## 8. Reusing OmniWM code

Source: [OmniNull/OmniWM](https://github.com/OmniNull/OmniWM). Its [architecture guide](https://omniwm.app/developers/architecture/) is worth reading: it is effectively a catalogue of macOS window-manager bugs and their fixes.

| OmniWM file | Used for | Changes needed |
|---|---|---|
| `Core/Animation/SpringAnimation.swift` | Springs | Imported unchanged in M5; a small stand-in provides its `clamped(to:)` helper |
| `Core/Layout/Niri/NiriConstraintSolver.swift` | v2: splitting a column's height within min/max sizes | Replace `NodeId` |
| `Core/Layout/SideHiding.swift` | Its rule, the opposite edge when a parked window would overlap another display | Re-implemented in `Layout.swift` for M8: a few lines without OmniWM's monitor types |
| `Core/PrivateAPIs.swift` | Window IDs, single-window focus | Imported unchanged in M1; a small stand-in logs its diagnostics calls, and exowm links the private SkyLight framework |
| `Core/SkyLight/` (subset) | Window list, Spaces, window ordering (batch moves are refused to exowm, §6.4) | Drop the tracing hooks; keep the fallbacks |
| `Core/Ax/` | Reference for per-app threads and frame verification | Re-implement, much smaller |
| `Core/Border/`, `Core/Surface/TabRail*` | Reference for the focus border and tab bar | Focus border re-implemented in M6, much smaller (no private layer properties or level queries); tab bar in v2 |
| `Scripts/omniwm-dev.sh` | Building, signing and installing the dev app | Rename, simplify |

**Import process**

1. Pin one OmniWM commit.
2. Copy each file unchanged, in its own commit: "Import SideHiding.swift from OmniNull/OmniWM@\<sha\>".
3. Keep its licence and copyright header. Add a "Modified for exowm, \<date\>" line with the first change.
4. List the file in `NOTICE`, with the commit.
5. To pick up upstream fixes later, run `git diff <sha>..main -- <path>` in an OmniWM checkout.

---

## 9. Environment and development setup

**Hardware.** A MacBook Pro 16" (M3 Max) on macOS 27.2, used with one display at a time:
- **Docked** (lid always closed): LG HDR 4K, 3008 × 1692 pt (1662 pt usable), 60 Hz.
- **Mobile:** the built-in screen, 1728 × 1117 pt at default scaling (about 1080 pt usable below the notched menu bar), 120 Hz.

**macOS settings exowm relies on** (all currently correct):
- "Displays have separate Spaces": on (the default).
- macOS window tiling (drag to screen edge, ⌥ accelerator): off.
- Stage Manager: off.
- One native Space is recommended.

**Permissions:** Accessibility only in v1. Carbon hotkeys need nothing more. Trackpad gestures (after v1) may add Input Monitoring.

**Other window managers:** exowm pauses while OmniWM, AeroSpace, Amethyst or yabai runs, and resumes when it quits. Rectangle Pro can keep running.

**Build**
- Use Xcode's Swift 6.4. Remove the stale `/opt/homebrew/bin/swift` shim first: it shadows Apple's `swift`.
- SwiftPM builds the binary. A script then:
  - bundles `exowm Dev.app` into `~/Applications` (bundle ID `com.jfboily.exowm.dev`);
  - signs it with a stable self-signed identity, so the Accessibility permission survives rebuilds;
  - points it at `~/.config/exowm-dev/`.
- exowm runs as a menu-bar agent with no Dock icon. Launch at login comes later.

---

## 10. Testing

- **Unit tests (ExoCore):** every command, including the edge cases: full columns, wrap-around, empty workspaces, closing the last window.
- **Layout snapshots:** fixed inputs produce known frames, for both screens (the LG at 3008 × 1662 and the built-in screen at about 1728 × 1080, 16-pt gaps), including parking.
- **Random command sequences**, checked against the invariants (§3.2).
- **Debug builds** assert the invariants after every change.
- **Manual smoke test** on the real app set: Zen, Safari, Chrome, Dia, Firefox, Zed, Ghostty, Outlook, Messages, Discord, Spotify, Codex, Commander One, Finder, System Settings. Include undocking and re-docking with stacked and parked windows.
- **Logging:** `os.Logger` categories (events, layout, ax, focus) and a "Dump state" menu item.

---

## 11. Milestones

| Milestone | Scope | Done when |
|---|---|---|
| ✅ M0 Skeleton | Repo, LICENSE, NOTICE, package, bundle-and-sign script, menu-bar item, Accessibility prompt, conflict check, window listing | exowm Dev launches and logs your windows |
| ✅ M1 Strip | One workspace; windows join and leave; window-level check; one window per column; focus ←/→; move column; width presets; minimal reveal; parking; hard-coded keys; echo filters; unpark on quit | You can work for an hour on the LG with it |
| ✅ M2 Stacks | 1–3 windows per column; stack, pop, move; reorder; focus ↑/↓; heights by weight; refusing a fourth window | Stacking feels right |
| ✅ M3 Config | TOML with live reload; keys, gaps, widths, rules; layout survives exowm restarts (same window IDs) | Saving the file changes behaviour instantly |
| ✅ M4 Workspaces | 1–9 with switch, send, back-and-forth; parking hidden workspaces; following ⌘-Tab; drift repair; menu-bar indicator | Your ⌥1–9 workflow works |
| ✅ M5 Animation | Spike SkyLight vs Accessibility moves; display link; springs; mailboxes | Scrolling looks smooth on both screens |
| ✅ M6 Focus border | Border panel that follows the animation | The border tracks the focused window mid-animation |
| ✅ M7 Centre and present | ⌥C centres the focused column and scrolls back; ⌥V presentation mode (§3.12). Replaces tabbed columns, moved to v2 on 2026-09-29 | The presented window comes back to its place, stack included |
| ✅ M8 Multiple displays | Workspaces across displays (§3.11), connecting and disconnecting, ⌥D and ⌥⇧D, parking that avoids other displays, the fastest display's clock | The laptop with an external monitor works, and docking or undocking never loses the workspace you're on |
| ✅ M9 Hardening → v1.0 | Windows back in their places after minimize, hide, full screen, recreation and app restarts (slot memory, §3.6); full-screen Spaces left alone; sleep and wake; Open at Login | Daily driver |
| After v1 | Trackpad scrolling, tabbed columns, configured sizes and minimum heights, edge masks, overview, dimming, minimap, IPC/CLI, animated workspace switch, GUI settings | |

---

## 12. Licensing

- exowm is GPL-2.0-only. `LICENSE` holds the GPL v2 text.
- New files start with:
  ```swift
  // SPDX-License-Identifier: GPL-2.0-only
  // Copyright (C) 2026 <your name>
  ```
- Imported OmniWM files keep their header and get a modification note (§8).
- Dependencies must be compatible with GPL-2.0-only. MIT, BSD and zlib are fine; Apache-2.0 and GPL-3.0 are not.
- `NOTICE` lists every third-party file or package, with its origin.

---

## 13. Open questions

**Open**

None right now.

**Dropped in 0.3 (2026-09-28)**

- Q15, stacks that stop fitting after undocking: without minimum sizes, stacks always fit (D11).

**Resolved in 0.2 (2026-09-28): defaults accepted**

| # | Question | Answer |
|---|---|---|
| Q1 | Explicit stack/pop keys | Yes: ⌥[ ⌥] stack, ⌥⇧[ ⌥⇧] pop, replacing OmniWM's resize on those keys |
| Q2 | Stacking into a full column | Refused, with a border flash |
| Q3 | 3-window cap on tabbed columns | Yes |
| Q4 | Laptop screen position | Superseded on 2026-09-30: any arrangement works (D9, §3.11) |
| Q5 | Where new windows go | A new column right of the focused one |
| Q6 | Default column width | 1/2 |
| Q7 | Wrap-around focus | Yes |
| Q8 | A lone window fills the screen | Yes |
| Q9 | Focus after sending a window | Stays |
| Q10 | Restored (unminimised) windows | A new column next to the focused one |
| Q11 | Dragging a tiled window | Snaps back; reordering by drag may come later |
| Q12 | Workspace switch | Instant in v1 |
| Q13 | Keys for toggle floating and centre column | None by default; bind them in the config. "Send to next display" was dropped with D9, and came back with M8 (⌥⇧D). Centre column got ⌥C on 2026-09-30: French is typed on a CA-FR layout, so losing ⌥C's ç doesn't matter |
| Q14 | Workspace indicator | A menu-bar item |

---

*History:*
- *0.1 (2026-09-28): first draft.*
- *0.2 (2026-09-28): defaults accepted for Q1–Q14; one display at a time (clamshell) replaces two-display support; Q15 added.*
- *0.3 (2026-09-28): minimum window sizes moved to v2 (D11); Q15 dropped.*
- *0.3.1 (2026-09-28): windows of apps without a Dock icon are ignored, not floated (found by the M0 window list).*
- *0.3.2 (2026-09-28): only windows on the window server's normal level are managed; always-on-top, desktop and menu-bar windows are ignored (§3.6).*
- *0.3.3 (2026-09-28): minimum widths are learned automatically (D11), after apps refusing the 1/3 preset overlapped their neighbours in M1 testing.*
- *0.4 (2026-09-28): M1 done. Rectangle and Rectangle Pro only warn; hidden apps come back as new columns until M9; SideHiding isn't needed with one display; PrivateAPIs.swift imported unchanged.*
- *0.5 (2026-09-29): M2 done. Columns remember their last-focused window; height nudges and balance defined; refusals beep until M6; frames are written position first (§6.5).*
- *0.6 (2026-09-29): M3 done. config.toml with live reload (layout, keys, rules), how problems are handled, starter file, saved layout; `reveal = "center"`; the window list shows bundle IDs.*
- *0.7 (2026-09-29): M4 done. Floating windows park with their workspace; sent windows keep their width; minimized and hidden windows return to their own workspace; following focus settles for a second after a switch; "previous workspace" has no default key; state.json version 2.*
- *0.8 (2026-09-29): M5 done. SkyLight refuses to move other apps' windows (the spike), so windows animate through Accessibility: springs on strip positions, position-only writes every display frame, sizes once per change. `[animation]` settings; per-app queues described as built (§6.3).*
- *0.9 (2026-09-29): M6 done. The focus border is a panel ordered right below the focused window with AppKit (SkyLight ordering not needed), with the window server's corner radius; it follows animations, hides when focus leaves the tiled windows, and blinks when a stack is refused. `[border]` settings. Floating windows get no ring.*
- *0.9.1 (2026-09-29): tabbed columns moved to v2 (D6); M7 is skipped, and the milestone numbers stay as they were.*
- *0.9.2 (2026-09-29): phantom columns fixed. Windows join only when on screen (§3.6); app quits are also caught through each app's `isTerminated`, rescans that get no answer, and a per-minute sweep of windows the window server no longer has. Found when Phone, launched in the background, left an empty column.*
- *0.10 (2026-09-30): M7 becomes centring and presentation (§3.12), asked for while dog-fooding: ⌥C centres the focused column and scrolls back, ⌥V shows the focused window alone. Presentation replaces the planned ⌥↩ maximise.*
- *0.11 (2026-09-30): several displays at once (D9 changed, §3.11): workspaces belong to no display; ⌥N shows a hidden workspace on the focused display or goes to the one showing it; ⌥D focuses the next display and ⌥⇧D moves the workspace there; a display change never hides the workspace you're on, and a display that comes back takes back its workspace; parking avoids other displays; the clock runs on the fastest display. M8 becomes Multiple displays.*
- *0.12 (2026-09-30): M9 hardening: windows go back to their places after minimize, hide, full screen, being recreated, or their app restarting, including across reboots (§3.6); a window Accessibility doesn't list is gone only if the window server doesn't have it; apps' hidden windows leave and come back; sleep and wake; Open at Login in the menu.*
- *1.0 (2026-09-30): M9 done, and exowm 1.0. Tabbed columns, trackpad scrolling and the rest of §11's "After v1" list come next.*
- *1.1 (2026-09-30): the ⌥W workspace switcher (§3.13), with miniatures and hold-and-release.*
- *1.1.1 (2026-10-05): windows are classed by what they can do when their type is wrong (JetBrains IDEs); the window list shows each window's Accessibility role, subrole, modality, minimize and full screen, and SIGUSR1 writes it.*
- *1.1.2 (2026-10-07): an app icon (three columns, the focused one blue, on light paper), drawn by Scripts/icon.swift, and the same columns in the menu bar.*
- *1.2 (2026-10-22): each display has its own range of workspaces (D12, §3.11); ⌥⇧D sends the focused window to the next display instead of moving the workspace; the menu bar shows every display's workspace.*
- *1.3 (2026-10-23): the settings window (§6.9), with a tab per part of config.toml, keys and rules included.*
- *1.3.1 (2026-10-29): Pause puts every window fully on screen, strip columns partly past the edge included; resuming forgets what had focus before the pause; SIGUSR2 toggles Pause.*
- *1.4 (2026-10-30): full-width mode, ⌃⌥F (§3.14), and the ⌥Tab column switcher (§3.15).*
- *1.5 (2026-11-13): the circular strip, now the default (§3.4), and rebalancing, ⌃⌥B (§3.16).*
- *1.6 (2026-11-13): floating windows one key away (§3.17): in the ⌥Tab switcher, ⌥F to bring them forward in a staircase or tuck them away, ⌥T to float or tile a window. Apps that become regular after launching, like 1Password, are managed.*
- *1.7 (2026-11-18): sending a window to another workspace takes you along, focused there (§3.10); `[workspaces] follow = false` stays.*
- *1.8 (2026-11-20): fixes from the review before distributing: a damaged saved layout no longer crashes exowm; private functions looked up at run time (§6.4); Open at Login through a launch agent that restarts exowm after a crash (§6.11); `[keys] modifier = "ctrl+opt"` for layouts that type with ⌥ (§4); moving and stacking cross the ring's seam, and wrapping round a ring of three goes the right way (§3.4).*
