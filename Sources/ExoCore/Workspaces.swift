// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// The nine virtual workspaces (DESIGN.md §3.10): one on each display, the others parked. Tiled
/// windows live in a workspace's strip; floating windows only remember which workspace they belong to.
/// Each display has its own range of them, the leftmost display the first (§3.11).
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
    /// The connected displays, left to right then top to bottom.
    public private(set) var displays: [DisplayID] = []
    /// Every workspace, the most recently active first: each display shows the most recent of its own.
    private var recent = Array(0 ..< Workspaces.count)
    /// How many workspaces the keys offer: the ones shared out between the displays.
    private var limit = Workspaces.count
    /// The displays showing every column at full width (DESIGN.md §3.14), connected or not.
    public private(set) var fullWidth: Set<DisplayID> = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case spaces, active, previous, floating, recent, fullWidth
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A damaged file, or one from another version, mustn't crash exowm at every launch: exactly
        // nine workspaces, and only indices among them, are taken; anything else is dropped.
        let saved = try container.decode([Workspace].self, forKey: .spaces).prefix(Workspaces.count).map { $0.sanitized() }
        spaces = saved + Array(repeating: Workspace(), count: Workspaces.count - saved.count)
        let valid = 0 ..< Workspaces.count
        let active = try container.decode(Int.self, forKey: .active)
        self.active = valid.contains(active) ? active : 0
        previous = try container.decodeIfPresent(Int.self, forKey: .previous).flatMap { valid.contains($0) ? $0 : nil }
        floating = try container.decode([WindowID: Int].self, forKey: .floating).filter { valid.contains($0.value) }
        // Saved before 1.2, or not a full order: the active one first, then in order.
        let recent = try container.decodeIfPresent([Int].self, forKey: .recent) ?? []
        self.recent = recent.sorted() == Array(valid) ? recent : [self.active] + valid.filter { $0 != self.active }
        fullWidth = try container.decodeIfPresent(Set<DisplayID>.self, forKey: .fullWidth) ?? []
    }

    /// Saves which workspaces were on screen as the order they were used in: which displays are
    /// connected is found out again.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(spaces, forKey: .spaces)
        try container.encode(active, forKey: .active)
        try container.encodeIfPresent(previous, forKey: .previous)
        try container.encode(floating, forKey: .floating)
        try container.encode(recent, forKey: .recent)
        try container.encode(fullWidth, forKey: .fullWidth)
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

    /// The workspaces `display` holds (DESIGN.md §3.11): the keys' workspaces shared out in order, left
    /// to right, the last display taking any spare ones, so with two displays 1–4 and 5–9. The last
    /// display also holds the ones beyond the keys'. Before the displays are known, there's one range.
    public func range(of display: DisplayID) -> Range<Int> {
        guard let position = displays.firstIndex(of: display) else { return 0 ..< 0 }
        return Self.ranges(displays: displays.count, limit: limit)[position]
    }

    /// Each of `displays` displays' workspaces, left to right, sharing out the first `limit`.
    public static func ranges(displays: Int, limit: Int) -> [Range<Int>] {
        (0 ..< displays).map { position in
            let start = position * limit / displays
            let end = position == displays - 1 ? Workspaces.count : (position + 1) * limit / displays
            return start ..< max(start, end)
        }
    }

    /// The display workspace `index` belongs on.
    public func home(of index: Int) -> DisplayID? {
        displays.first { range(of: $0).contains(index) }
    }

    /// Whether workspace `index` is laid out with every column at full width: its display is in
    /// full-width mode, the one showing it or, while it's hidden, the one it belongs on.
    public func isFullWidth(_ index: Int) -> Bool {
        guard let display = display(showing: index) ?? home(of: index) else { return false }
        return fullWidth.contains(display)
    }

    /// ⌃⌥F: the focused display's columns all go full width, or back to their own widths. The display
    /// remembers it, for next time it's connected.
    public mutating func toggleFullWidth() {
        guard let focusedDisplay else { return }
        if fullWidth.remove(focusedDisplay) == nil { fullWidth.insert(focusedDisplay) }
    }

    /// Every display back to showing columns at their own widths.
    public mutating func endFullWidth() {
        fullWidth = []
    }

    /// ⌥N (DESIGN.md §3.11): the workspace shows on its own display, which gets focus.
    public mutating func activate(_ index: Int) {
        guard spaces.indices.contains(index), index != active else { return }
        previous = active
        active = index
        settle()
    }

    /// Moves focus to another display, and so to the workspace it shows.
    public mutating func focus(display: DisplayID) {
        guard let index = shown[display], display != focusedDisplay else { return }
        activate(index)
    }

    /// The workspace `step` places along from the active one among its display's (wrapping), for
    /// next and previous workspace. Only the ones the keys offer.
    public func neighbour(_ step: Int) -> Int {
        let own = focusedDisplay.map(range(of:)) ?? 0 ..< limit
        let offered = Array(own.clamped(to: 0 ..< max(limit, 1)))
        guard let position = offered.firstIndex(of: active) else { return active }
        return offered[((position + step) % offered.count + offered.count) % offered.count]
    }

    /// Brings the workspaces in line with the connected displays, given left to right then top to
    /// bottom, sharing out the first `limit` workspaces between them (DESIGN.md §3.11). Each display
    /// shows the one of its own used last, and the active workspace stays active, on its display.
    public mutating func setDisplays(_ displays: [DisplayID], limit: Int = Workspaces.count) {
        guard !displays.isEmpty else { return }
        self.displays = displays
        self.limit = min(max(limit, 1), Workspaces.count)
        settle()
    }

    /// Puts the active workspace first among the recent ones, then each display on its most recent.
    private mutating func settle() {
        recent.removeAll { $0 == active }
        recent.insert(active, at: 0)
        guard !displays.isEmpty else { return }
        shown = [:]
        for display in displays {
            let own = range(of: display)
            shown[display] = recent.first(where: own.contains)
        }
        focusedDisplay = home(of: active)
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
        restored.recent = recent
        restored.fullWidth = fullWidth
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
