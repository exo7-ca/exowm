// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// The nine virtual workspaces (DESIGN.md §3.10): one shown at a time, the others parked. Tiled
/// windows live in a workspace's strip; floating windows only remember which workspace they belong to.
public struct Workspaces: Equatable, Codable, Sendable {
    public static let count = 9

    public private(set) var spaces = Array(repeating: Workspace(), count: Workspaces.count)
    /// Index of the workspace on screen.
    public private(set) var active = 0
    /// The workspace shown before this one, for back-and-forth.
    public private(set) var previous: Int?
    /// Each floating window's workspace.
    public private(set) var floating: [WindowID: Int] = [:]

    public init() {}

    public var current: Workspace {
        get { spaces[active] }
        set { spaces[active] = newValue }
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

    public mutating func activate(_ index: Int) {
        guard spaces.indices.contains(index), index != active else { return }
        previous = active
        active = index
    }

    /// Adds a tiled window to a workspace: a new column right of its selection, selected there.
    public mutating func addTiled(_ window: WindowID, to index: Int, width: Double) {
        guard spaces.indices.contains(index), self.index(of: window) == nil else { return }
        spaces[index].insert(window, width: width)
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
