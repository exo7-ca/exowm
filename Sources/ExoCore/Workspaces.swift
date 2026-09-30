// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// The nine virtual workspaces (DESIGN.md §3.10): one on each display, the others parked. Tiled
/// windows live in a workspace's strip; floating windows only remember which workspace they belong to.
public struct Workspaces: Equatable, Codable, Sendable {
    public static let count = 9

    public private(set) var spaces = Array(repeating: Workspace(), count: Workspaces.count)
    /// Index of the workspace keys act on: the one on the focused display.
    public private(set) var active = 0
    /// The workspace focused before this one, for back-and-forth.
    public private(set) var previous: Int?
    /// Each floating window's workspace.
    public private(set) var floating: [WindowID: Int] = [:]
    /// The workspace each connected display shows (DESIGN.md §3.11). Empty until the displays are known.
    public private(set) var shown: [DisplayID: Int] = [:]
    /// The display holding the focused window: it shows `active`.
    public private(set) var focusedDisplay: DisplayID?
    /// What each display showed when it was last connected, to show again when it comes back.
    public private(set) var remembered: [DisplayID: Int] = [:]
    /// The focused display before exowm restarted, to focus again once the displays are known.
    private var rememberedFocus: DisplayID?
    /// What a display showed before a departing display's workspace came onto it: it gets that back
    /// when the other display returns.
    private var displaced: [DisplayID: Int] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case spaces, active, previous, floating, displays, focusedDisplay
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        spaces = try container.decode([Workspace].self, forKey: .spaces)
        active = try container.decode(Int.self, forKey: .active)
        previous = try container.decodeIfPresent(Int.self, forKey: .previous)
        floating = try container.decode([WindowID: Int].self, forKey: .floating)
        remembered = try container.decodeIfPresent([DisplayID: Int].self, forKey: .displays) ?? [:]
        rememberedFocus = try container.decodeIfPresent(DisplayID.self, forKey: .focusedDisplay)
    }

    /// Saves what every display shows or last showed; which ones are connected is found out again.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(spaces, forKey: .spaces)
        try container.encode(active, forKey: .active)
        try container.encodeIfPresent(previous, forKey: .previous)
        try container.encode(floating, forKey: .floating)
        try container.encode(remembered.merging(shown) { $1 }, forKey: .displays)
        try container.encodeIfPresent(focusedDisplay ?? rememberedFocus, forKey: .focusedDisplay)
    }

    public var current: Workspace {
        get { spaces[active] }
        set { spaces[active] = newValue }
    }

    /// Changes one workspace in place, like the scroll offset of one on another display.
    public mutating func modify(_ index: Int, _ change: (inout Workspace) -> Void) {
        guard spaces.indices.contains(index) else { return }
        change(&spaces[index])
    }

    /// Tiled windows in every workspace.
    public var tiledWindows: [WindowID] {
        spaces.flatMap(\.windows)
    }

    /// The workspace a tiled or floating window belongs to.
    public func index(of window: WindowID) -> Int? {
        floating[window] ?? spaces.firstIndex { $0.contains(window) }
    }

    public func isFloating(_ window: WindowID) -> Bool {
        floating[window] != nil
    }

    // MARK: Displays

    /// Whether any display shows workspace `index`. Before the displays are known, only the active one.
    public func isVisible(_ index: Int) -> Bool {
        shown.isEmpty ? index == active : shown.values.contains(index)
    }

    public func display(showing index: Int) -> DisplayID? {
        shown.first { $0.value == index }?.key
    }

    /// ⌥N (DESIGN.md §3.11): a workspace on another display is where focus goes; otherwise it
    /// replaces the one on the focused display.
    public mutating func activate(_ index: Int) {
        guard spaces.indices.contains(index), index != active else { return }
        previous = active
        if let display = display(showing: index) {
            focusedDisplay = display
        } else if let focusedDisplay {
            shown[focusedDisplay] = index
        }
        active = index
    }

    /// Moves focus to another display, and so to the workspace it shows.
    public mutating func focus(display: DisplayID) {
        guard let index = shown[display], display != focusedDisplay else { return }
        focusedDisplay = display
        if index != active {
            previous = active
            active = index
        }
    }

    /// Brings the workspaces in line with the connected displays, in order, `main` being the one with
    /// the menu bar (DESIGN.md §3.11). A display that went away remembers its workspace. The active
    /// workspace never hides: if its display went away, it moves to the main display. A display that
    /// comes back takes back what it showed, even from another display, which then gets back what it
    /// showed before; a new display shows the first empty workspace below `limit`.
    public mutating func setDisplays(_ displays: [DisplayID], main: DisplayID, limit: Int = Workspaces.count) {
        guard !displays.isEmpty else { return }
        let connected = Set(displays)
        for (display, index) in shown where !connected.contains(display) {
            remembered[display] = index
            shown[display] = nil
        }
        displaced = displaced.filter { connected.contains($0.key) }
        if let focusedDisplay, connected.contains(focusedDisplay) {
            shown[focusedDisplay] = active
        } else {
            let target = rememberedFocus.flatMap { connected.contains($0) ? $0 : nil } ?? (connected.contains(main) ? main : displays[0])
            if let before = shown[target] ?? remembered[target], before != active { displaced[target] = before }
            shown[target] = active
            focusedDisplay = target
        }
        rememberedFocus = nil
        let settled = Set(shown.keys)
        for display in displays where shown[display] == nil {
            guard let index = remembered[display] else {
                shown[display] = firstFree(limit: limit)
                continue
            }
            // Only from a display that was already there: two returning displays don't fight over one.
            if let holder = self.display(showing: index) {
                guard settled.contains(holder) else {
                    shown[display] = firstFree(limit: limit)
                    continue
                }
                shown[holder] = nil
                shown[display] = index
                if focusedDisplay == holder { focusedDisplay = display }
                if let before = displaced.removeValue(forKey: holder), self.display(showing: before) == nil {
                    shown[holder] = before
                } else {
                    shown[holder] = firstFree(limit: limit)
                }
            } else {
                shown[display] = index
            }
        }
    }

    /// The first empty workspace no display shows, below `limit` if possible; failing that, any
    /// hidden one.
    private func firstFree(limit: Int) -> Int? {
        let taken = Set(shown.values)
        let free = spaces.indices.filter { !taken.contains($0) }
        let empty = free.filter(isEmpty)
        return empty.first(where: { $0 < limit }) ?? free.first(where: { $0 < limit }) ?? free.first
    }

    private func isEmpty(_ index: Int) -> Bool {
        spaces[index].windows.isEmpty && !floating.values.contains(index)
    }

    /// ⌥⇧D: the focused display's workspace and `display`'s swap places, and focus goes along with
    /// the workspace you're on (DESIGN.md §3.11). Moving onto a display showing an empty workspace
    /// leaves this display the next hidden workspace with windows (below `limit`), not that empty one.
    public mutating func swapFocused(with display: DisplayID, limit: Int = Workspaces.count) {
        guard let focusedDisplay, display != focusedDisplay, let other = shown[display] else { return }
        let moving = active
        shown[display] = moving
        let taken = Set(shown.values)
        let count = min(limit, spaces.count)
        let next = (1 ..< max(count, 1)).lazy.map { (moving + $0) % count }.first { !taken.contains($0) && !self.isEmpty($0) }
        shown[focusedDisplay] = isEmpty(other) ? next ?? other : other
        self.focusedDisplay = display
    }

    /// Adds a tiled window to a workspace: a new column right of its selection, selected there.
    public mutating func addTiled(_ window: WindowID, to index: Int, width: Double) {
        guard spaces.indices.contains(index), self.index(of: window) == nil else { return }
        spaces[index].insert(window, width: width)
    }

    /// Puts a tiled window back where it was in workspace `index` (see `Workspace.restore`).
    public mutating func restoreTiled(_ window: WindowID, to slot: Slot, in index: Int, limit: Int) -> Bool {
        guard spaces.indices.contains(index), self.index(of: window) == nil else { return false }
        return spaces[index].restore(window, to: slot, limit: limit)
    }

    /// Where each of `windows` sits, with its workspace, left to right: to put them back after their
    /// app restarts.
    public func slots(of windows: [WindowID]) -> [(window: WindowID, workspace: Int, slot: Slot)] {
        spaces.indices.flatMap { index in
            spaces[index].windows.filter(windows.contains).compactMap { window in
                spaces[index].slot(of: window).map { (window, index, $0) }
            }
        }
    }

    /// The same workspaces with windows renamed: IDs that came back different after their app restarted.
    public func renaming(_ names: [WindowID: WindowID]) -> Workspaces {
        guard !names.isEmpty else { return self }
        var renamed = self
        renamed.spaces = spaces.map { $0.renaming(names) }
        renamed.floating = Dictionary(floating.map { (names[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        return renamed
    }

    public mutating func addFloating(_ window: WindowID, to index: Int) {
        guard spaces.indices.contains(index), self.index(of: window) == nil else { return }
        floating[window] = index
    }

    public mutating func remove(_ window: WindowID) {
        floating[window] = nil
        for index in spaces.indices where spaces[index].contains(window) {
            spaces[index].remove(window)
        }
    }

    /// Moves a window to another workspace. A tiled one keeps its column's width and becomes a new
    /// column right of the target's selection; the workspace it left falls back to another selection.
    public mutating func send(_ window: WindowID, to target: Int) {
        guard spaces.indices.contains(target), let source = index(of: window), source != target else { return }
        if floating[window] != nil {
            floating[window] = target
            return
        }
        let column = spaces[source].columnIndex(of: window).map { spaces[source].columns[$0] }
        spaces[source].remove(window)
        spaces[target].insert(window, width: column?.width ?? 0.5)
    }

    /// The saved workspaces with only the windows still around. Windows keep the workspace they were
    /// saved in if they're still tiled (or floating) the same way; others go to `home` (a rule, say),
    /// or else the active workspace.
    public func restored(
        tiled: [WindowID],
        floating floatingWindows: [WindowID],
        home: (WindowID) -> Int?,
        width: (WindowID) -> Double
    ) -> Workspaces {
        var restored = Workspaces()
        restored.active = active
        restored.previous = previous
        restored.remembered = remembered.merging(shown) { $1 }
        restored.rememberedFocus = focusedDisplay ?? rememberedFocus
        var placed = Set<WindowID>()
        for index in spaces.indices {
            let kept = tiled.filter { spaces[index].contains($0) }
            restored.spaces[index] = spaces[index].restored(keeping: kept, width: width)
            placed.formUnion(kept)
        }
        for window in tiled where !placed.contains(window) {
            restored.spaces[home(window) ?? active].append(window, width: width(window))
        }
        for window in floatingWindows {
            restored.floating[window] = floating[window] ?? home(window) ?? active
        }
        return restored
    }
}
