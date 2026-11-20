// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

public enum Direction: Sendable {
    case left
    case right
    case up
    case down

    var isHorizontal: Bool { self == .left || self == .right }
    /// −1 towards the start of the strip (or the top of a column), +1 towards the end.
    var step: Int { self == .left || self == .up ? -1 : 1 }
}

/// What a move did. `refused` means the target column was full (DESIGN.md §3.7).
public enum MoveResult: Sendable {
    case moved
    case unchanged
    case refused
}

/// One slot in the strip: 1–3 windows stacked top to bottom, sharing one width.
public struct Column: Equatable, Codable, Sendable {
    public var windows: [WindowID]
    /// Proportion of the working width (DESIGN.md §3.3).
    public var width: Double
    /// The width to return to when full width is toggled off.
    public var widthBeforeFullWidth: Double?
    /// The window focus goes to when it arrives from another column: the last one focused here.
    public var active: WindowID?
    /// Height weights (DESIGN.md §3.3). Windows without one weigh 1.
    public var weights: [WindowID: Double] = [:]

    public init(windows: [WindowID], width: Double) {
        self.windows = windows
        self.width = width
        active = windows.first
    }

    public func weight(of window: WindowID) -> Double {
        weights[window] ?? 1
    }

    /// `active` if it's still in the column, else the top window.
    public var activeWindow: WindowID? {
        if let active, windows.contains(active) { return active }
        return windows.first
    }

    /// The window that slides into the removed one's place becomes active if it was.
    mutating func removeWindow(_ window: WindowID) {
        guard let index = windows.firstIndex(of: window) else { return }
        windows.remove(at: index)
        weights[window] = nil
        if active == window {
            active = windows.isEmpty ? nil : windows[min(index, windows.count - 1)]
        }
    }
}

/// A workspace's strip of columns, its selection and its scroll position (DESIGN.md §3).
public struct Workspace: Equatable, Codable, Sendable {
    public private(set) var columns: [Column] = []
    public private(set) var selection: WindowID?
    /// The strip coordinate shown at the left edge of the working area (DESIGN.md §5).
    public var scrollOffset: Double = 0
    /// Recently selected windows, most recent last.
    private var history: [WindowID] = []
    private static let historyLimit = 32
    /// While the selected column is centred (⌥C), where the view was before (DESIGN.md §3.12).
    public private(set) var offsetBeforeCentering: Double?
    /// The window shown alone, in presentation mode (⌥V, DESIGN.md §3.12).
    public private(set) var presented: WindowID?

    /// Centring and presentation are moments, not layout: they aren't saved.
    private enum CodingKeys: String, CodingKey {
        case columns, selection, scrollOffset, history
    }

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

    /// The window selected before the current selection, if it's still here.
    public var previousSelection: WindowID? {
        history.dropLast().last { $0 != selection && contains($0) }
    }

    // MARK: Adding and removing windows

    /// Adds `window` as a new column right of the selected one (or at the end) and selects it.
    public mutating func insert(_ window: WindowID, width: Double) {
        guard !contains(window) else { return }
        let index = selectedColumnIndex.map { $0 + 1 } ?? columns.endIndex
        columns.insert(Column(windows: [window], width: width), at: index)
        select(window)
    }

    /// This saved strip with only the windows in `present` left, followed by the new ones in their
    /// given order: how the layout comes back after exowm restarts (DESIGN.md §6.8).
    public func restored(keeping present: [WindowID], width: (WindowID) -> Double) -> Workspace {
        var workspace = self
        let stillHere = Set(present)
        for window in workspace.windows where !stillHere.contains(window) {
            workspace.remove(window)
        }
        for window in present where !workspace.contains(window) {
            workspace.append(window, width: width(window))
        }
        return workspace
    }

    /// Puts `window` back in `slot` (DESIGN.md §3.6): into its old column if one of that column's
    /// windows is still here and it has room (`limit`), next to it if not, else as a column between
    /// its old neighbours. `false` if none of those windows is left. The selection doesn't change.
    public mutating func restore(_ window: WindowID, to slot: Slot, limit: Int) -> Bool {
        guard !contains(window) else { return true }
        func column(holdingAny windows: [WindowID]) -> Int? {
            columns.firstIndex { $0.windows.contains(where: windows.contains) }
        }
        if let index = column(holdingAny: slot.columnMates) {
            guard columns[index].windows.count < limit else {
                columns.insert(Column(windows: [window], width: slot.width), at: index + 1)
                return true
            }
            columns[index].windows.insert(window, at: min(slot.stackIndex, columns[index].windows.count))
            if let weight = slot.weight { columns[index].weights[window] = weight }
            return true
        }
        if let index = column(holdingAny: slot.leftNeighbours) {
            columns.insert(Column(windows: [window], width: slot.width), at: index + 1)
            return true
        }
        if let index = column(holdingAny: slot.rightNeighbours) {
            columns.insert(Column(windows: [window], width: slot.width), at: index)
            return true
        }
        return false
    }

    /// This strip as read from a saved layout, made safe to use: no empty columns, widths within
    /// 5–100 %, and a selection that's in it.
    func sanitized() -> Workspace {
        var workspace = self
        workspace.columns = columns.filter { !$0.windows.isEmpty }.map { column in
            var column = column
            column.width = column.width.isFinite ? min(max(column.width, 0.05), 1) : 0.5
            return column
        }
        if let selection, !workspace.contains(selection) { workspace.selection = workspace.columns.first?.activeWindow }
        workspace.history = history.filter(workspace.contains)
        if !workspace.scrollOffset.isFinite { workspace.scrollOffset = 0 }
        return workspace
    }

    /// The same strip with windows renamed: IDs that came back different after their app restarted.
    public func renaming(_ names: [WindowID: WindowID]) -> Workspace {
        var workspace = self
        for index in workspace.columns.indices {
            var column = workspace.columns[index]
            column.windows = column.windows.map { names[$0] ?? $0 }
            column.active = column.active.map { names[$0] ?? $0 }
            column.weights = Dictionary(column.weights.map { (names[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
            workspace.columns[index] = column
        }
        workspace.selection = selection.map { names[$0] ?? $0 }
        workspace.history = history.map { names[$0] ?? $0 }
        workspace.presented = presented.map { names[$0] ?? $0 }
        return workspace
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
        columns[index].removeWindow(window)
        if columns[index].windows.isEmpty {
            columns.remove(at: index)
        }
        history.removeAll { $0 == window }
        if presented == window { presented = nil }
        guard selection == window else { return }

        if let previous = history.last {
            selection = previous
        } else if columns.indices.contains(index) {
            selection = columns[index].activeWindow
        } else {
            selection = columns.last?.activeWindow
        }
    }

    /// Gives each column, left to right, a new width (⌃⌥B, DESIGN.md §3.16).
    public mutating func setWidths(_ widths: [Double]) {
        for (index, width) in zip(columns.indices, widths) {
            columns[index].width = width
            columns[index].widthBeforeFullWidth = nil
        }
    }

    /// The same workspace with every column at full width, as a display in full-width mode shows it
    /// (DESIGN.md §3.14). The columns' own widths stay untouched.
    public func widened() -> Workspace {
        var wide = self
        for index in wide.columns.indices {
            wide.columns[index].width = 1
        }
        return wide
    }

    // MARK: Focus

    /// Focusing another column ends centring; focusing another window ends presentation.
    public mutating func select(_ window: WindowID) {
        guard let index = columnIndex(of: window) else { return }
        if index != selectedColumnIndex { offsetBeforeCentering = nil }
        if window != presented { presented = nil }
        selection = window
        columns[index].active = window
        history.removeAll { $0 == window }
        history.append(window)
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }

    /// Left and right go to the neighbouring column's active window (wrapping if asked);
    /// up and down move within the column and stop at its ends.
    public mutating func focus(_ direction: Direction, wrap: Bool) {
        guard let current = selectedColumnIndex, let window = selection else {
            if let first = columns.first?.activeWindow { select(first) }
            return
        }
        if direction.isHorizontal {
            var target = current + direction.step
            if !columns.indices.contains(target) {
                guard wrap, columns.count > 1 else { return }
                target = (target + columns.count) % columns.count
            }
            if let next = columns[target].activeWindow { select(next) }
        } else {
            let stack = columns[current].windows
            guard let index = stack.firstIndex(of: window), stack.indices.contains(index + direction.step) else { return }
            select(stack[index + direction.step])
        }
    }

    // MARK: Centring and presentation

    public var isCentered: Bool {
        offsetBeforeCentering != nil
    }

    /// Centres the selected column on screen, or scrolls back to where the view was.
    public mutating func toggleCentered() {
        if let offset = offsetBeforeCentering {
            scrollOffset = offset
            offsetBeforeCentering = nil
        } else if selection != nil {
            offsetBeforeCentering = scrollOffset
        }
    }

    /// Shows the selected window alone, or ends that.
    public mutating func togglePresentation() {
        presented = presented == nil ? selection : nil
    }

    public mutating func endPresentation() {
        presented = nil
    }

    // MARK: Moving windows and columns

    /// Swaps the selected column with its neighbour. At the ends of the strip it does nothing, unless
    /// the strip is a ring (`wrap`, DESIGN.md §3.4): then the column crosses the seam, past the first
    /// (or last) column.
    public mutating func moveSelectedColumn(_ direction: Direction, wrap: Bool = false) {
        guard direction.isHorizontal, let current = selectedColumnIndex else { return }
        let target = current + direction.step
        if columns.indices.contains(target) {
            columns.swapAt(current, target)
        } else if wrap, columns.count == 2 {
            columns.swapAt(0, 1)
        } else if wrap, columns.count > 2 {
            // Round the ring, the last column's neighbour on the right is the first one, and the
            // first's on the left is the last: the column swaps places with it there.
            let column = columns.remove(at: current)
            columns.insert(column, at: direction == .right ? min(1, columns.count) : max(columns.count - 1, 0))
        }
    }

    /// Moves the selected window to the bottom of the neighbouring column, even out of a stack.
    /// Refused when that column already holds `limit` windows. On a ring (`wrap`), the first and last
    /// columns are neighbours.
    public mutating func stackSelected(_ direction: Direction, limit: Int, wrap: Bool = false) -> MoveResult {
        guard direction.isHorizontal, let window = selection, let source = selectedColumnIndex else { return .unchanged }
        var target = source + direction.step
        if !columns.indices.contains(target), wrap, columns.count > 1 {
            target = (target + columns.count) % columns.count
        }
        guard columns.indices.contains(target), target != source else { return .unchanged }
        guard columns[target].windows.count < limit else { return .refused }
        columns[source].removeWindow(window)
        columns[target].windows.append(window)
        columns[target].active = window
        if columns[source].windows.isEmpty {
            columns.remove(at: source)
        }
        return .moved
    }

    /// Moves the selected window out of its stack into a new column on that side, as wide as the old one.
    public mutating func popSelected(_ direction: Direction) -> MoveResult {
        guard direction.isHorizontal, let window = selection, let source = selectedColumnIndex,
              columns[source].windows.count > 1 else { return .unchanged }
        let width = columns[source].width
        columns[source].removeWindow(window)
        columns.insert(Column(windows: [window], width: width), at: direction == .left ? source : source + 1)
        return .moved
    }

    /// Left and right pop the window out of a stack, or stack a lone window into its neighbour
    /// (niri's "consume or expel"). Up and down swap it with its neighbour in the column.
    public mutating func moveSelectedWindow(_ direction: Direction, limit: Int, wrap: Bool = false) -> MoveResult {
        guard let window = selection, let current = selectedColumnIndex else { return .unchanged }
        if direction.isHorizontal {
            return columns[current].windows.count > 1 ? popSelected(direction) : stackSelected(direction, limit: limit, wrap: wrap)
        }
        guard let index = columns[current].windows.firstIndex(of: window),
              columns[current].windows.indices.contains(index + direction.step) else { return .unchanged }
        columns[current].windows.swapAt(index, index + direction.step)
        return .moved
    }

    // MARK: Sizes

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

    /// Grows or shrinks the selected column by `delta` of the working width, between 10 % and 100 %.
    public mutating func adjustSelectedWidth(by delta: Double) {
        guard let index = selectedColumnIndex else { return }
        columns[index].width = min(max(columns[index].width + delta, 0.1), 1)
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

    /// Grows or shrinks the selected window by `delta` of its column's height, keeping it between
    /// 10 % and 90 %. The other windows share the rest in their current proportions.
    public mutating func adjustSelectedHeight(by delta: Double) {
        guard let window = selection, let index = selectedColumnIndex, columns[index].windows.count > 1 else { return }
        let column = columns[index]
        let total = column.windows.reduce(0) { $0 + column.weight(of: $1) }
        let others = total - column.weight(of: window)
        let share = min(max(column.weight(of: window) / total + delta, 0.1), 0.9)
        columns[index].weights[window] = share * others / (1 - share)
    }

    public mutating func resetSelectedHeight() {
        guard let window = selection, let index = selectedColumnIndex else { return }
        columns[index].weights[window] = nil
    }

    /// Gives every window in the selected column the same height.
    public mutating func balanceSelectedColumn() {
        guard let index = selectedColumnIndex else { return }
        columns[index].weights = [:]
    }
}
