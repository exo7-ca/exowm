// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

public enum Direction: Sendable {
    case left
    case right
}

/// One slot in the strip. Holds a single window until stacks arrive in M2.
public struct Column: Equatable, Sendable {
    public var windows: [WindowID]
    /// Proportion of the working width (DESIGN.md §3.3).
    public var width: Double
    /// The width to return to when full width is toggled off.
    public var widthBeforeFullWidth: Double?

    public init(windows: [WindowID], width: Double) {
        self.windows = windows
        self.width = width
    }
}

/// A workspace's strip of columns, its selection and its scroll position (DESIGN.md §3).
public struct Workspace: Equatable, Sendable {
    public private(set) var columns: [Column] = []
    public private(set) var selection: WindowID?
    /// The strip coordinate shown at the left edge of the working area (DESIGN.md §5).
    public var scrollOffset: Double = 0
    /// Recently selected windows, most recent last.
    private var history: [WindowID] = []
    private static let historyLimit = 32

    public init() {}

    public var windows: [WindowID] { columns.flatMap(\.windows) }

    public func contains(_ window: WindowID) -> Bool {
        columnIndex(of: window) != nil
    }

    public func columnIndex(of window: WindowID) -> Int? {
        columns.firstIndex { $0.windows.contains(window) }
    }

    public var selectedColumnIndex: Int? {
        selection.flatMap(columnIndex(of:))
    }

    /// Adds `window` as a new column right of the selected one (or at the end) and selects it.
    public mutating func insert(_ window: WindowID, width: Double) {
        guard !contains(window) else { return }
        let index = selectedColumnIndex.map { $0 + 1 } ?? columns.endIndex
        columns.insert(Column(windows: [window], width: width), at: index)
        select(window)
    }

    /// Adds `window` as a new column at the end without changing the selection.
    public mutating func append(_ window: WindowID, width: Double) {
        guard !contains(window) else { return }
        columns.append(Column(windows: [window], width: width))
    }

    /// Removes `window`. If it was selected, the previously selected window takes over,
    /// or else the column that slid into its place, or else the one left of it.
    public mutating func remove(_ window: WindowID) {
        guard let index = columnIndex(of: window) else { return }
        columns[index].windows.removeAll { $0 == window }
        if columns[index].windows.isEmpty {
            columns.remove(at: index)
        }
        history.removeAll { $0 == window }
        guard selection == window else { return }

        if let previous = history.last {
            selection = previous
        } else if columns.indices.contains(index) {
            selection = columns[index].windows.first
        } else {
            selection = columns.last?.windows.first
        }
    }

    public mutating func select(_ window: WindowID) {
        guard contains(window) else { return }
        selection = window
        history.removeAll { $0 == window }
        history.append(window)
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }

    public mutating func focus(_ direction: Direction, wrap: Bool) {
        guard let current = selectedColumnIndex else {
            if let first = columns.first?.windows.first { select(first) }
            return
        }
        var target = direction == .left ? current - 1 : current + 1
        if !columns.indices.contains(target) {
            guard wrap, columns.count > 1 else { return }
            target = (target + columns.count) % columns.count
        }
        if let window = columns[target].windows.first {
            select(window)
        }
    }

    /// Swaps the selected column with its neighbour. Does nothing at the ends of the strip.
    public mutating func moveSelectedColumn(_ direction: Direction) {
        guard let current = selectedColumnIndex else { return }
        let target = direction == .left ? current - 1 : current + 1
        guard columns.indices.contains(target) else { return }
        columns.swapAt(current, target)
    }

    /// Steps the selected column to the next wider (or narrower) preset, wrapping around.
    public mutating func cycleSelectedWidth(forward: Bool, presets: [Double]) {
        guard let index = selectedColumnIndex else { return }
        let sorted = presets.sorted()
        guard let first = sorted.first, let last = sorted.last else { return }
        let width = columns[index].width
        let tolerance = 0.001
        columns[index].width = forward
            ? sorted.first { $0 > width + tolerance } ?? first
            : sorted.last { $0 < width - tolerance } ?? last
        columns[index].widthBeforeFullWidth = nil
    }

    /// Makes the selected column span the working area, or returns it to its previous width.
    public mutating func toggleSelectedFullWidth(fallbackWidth: Double) {
        guard let index = selectedColumnIndex else { return }
        if columns[index].width >= 0.999 {
            columns[index].width = columns[index].widthBeforeFullWidth ?? fallbackWidth
            columns[index].widthBeforeFullWidth = nil
        } else {
            columns[index].widthBeforeFullWidth = columns[index].width
            columns[index].width = 1
        }
    }
}
