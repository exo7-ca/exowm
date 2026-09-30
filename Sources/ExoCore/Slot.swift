// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// Where a window sat in a strip, so it can go back there when it returns (DESIGN.md §3.6): the
/// other windows of its column and its place among them, and the windows of the columns either side,
/// in case its own column is gone by then.
public struct Slot: Equatable, Codable, Sendable {
    public var columnMates: [WindowID]
    public var stackIndex: Int
    public var leftNeighbours: [WindowID]
    public var rightNeighbours: [WindowID]
    public var width: Double
    public var weight: Double?

    public init(
        columnMates: [WindowID], stackIndex: Int, leftNeighbours: [WindowID], rightNeighbours: [WindowID],
        width: Double, weight: Double? = nil
    ) {
        self.columnMates = columnMates
        self.stackIndex = stackIndex
        self.leftNeighbours = leftNeighbours
        self.rightNeighbours = rightNeighbours
        self.width = width
        self.weight = weight
    }

    /// The same slot, with windows that came back under new IDs (after their app restarted) renamed.
    public func renaming(_ names: [WindowID: WindowID]) -> Slot {
        func rename(_ windows: [WindowID]) -> [WindowID] { windows.map { names[$0] ?? $0 } }
        var slot = self
        slot.columnMates = rename(columnMates)
        slot.leftNeighbours = rename(leftNeighbours)
        slot.rightNeighbours = rename(rightNeighbours)
        return slot
    }
}

extension Workspace {
    /// Where `window` is now, to put it back later.
    public func slot(of window: WindowID) -> Slot? {
        guard let index = columnIndex(of: window) else { return nil }
        let column = columns[index]
        return Slot(
            columnMates: column.windows.filter { $0 != window },
            stackIndex: column.windows.firstIndex(of: window) ?? 0,
            leftNeighbours: index > 0 ? columns[index - 1].windows : [],
            rightNeighbours: index + 1 < columns.count ? columns[index + 1].windows : [],
            width: column.width,
            weight: column.weights[window]
        )
    }
}
