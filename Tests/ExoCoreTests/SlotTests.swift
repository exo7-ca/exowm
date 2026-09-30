// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// Columns given as window numbers, top to bottom; every column half wide.
private func strip(_ columns: [[UInt32]]) -> Workspace {
    var workspace = Workspace()
    for column in columns {
        guard let first = column.first else { continue }
        workspace.append(window(first), width: 0.5)
        workspace.select(window(first))
        for number in column.dropFirst() {
            workspace.append(window(number), width: 0.5)
            workspace.select(window(number))
            _ = workspace.stackSelected(.left, limit: 3)
        }
    }
    return workspace
}

private func numbers(_ workspace: Workspace) -> [[UInt32]] {
    workspace.columns.map { $0.windows.map(\.number) }
}

@Suite("Slots")
struct SlotTests {
    @Test func aWindowGoesBackIntoItsStack() throws {
        var workspace = strip([[1], [2, 3], [4]])
        let slot = try #require(workspace.slot(of: window(3)))
        workspace.remove(window(3))
        let restored = workspace.restore(window(3), to: slot, limit: 3)
        #expect(restored)
        #expect(numbers(workspace) == [[1], [2, 3], [4]])
    }

    @Test func aLoneWindowGoesBackBetweenItsNeighboursAtItsWidth() throws {
        var workspace = strip([[1], [2], [3]])
        workspace.select(window(2))
        workspace.adjustSelectedWidth(by: 0.2)
        let slot = try #require(workspace.slot(of: window(2)))
        workspace.remove(window(2))
        let restored = workspace.restore(window(2), to: slot, limit: 3)
        #expect(restored)
        #expect(numbers(workspace) == [[1], [2], [3]])
        #expect(abs(workspace.columns[1].width - 0.7) < 0.001)
    }

    @Test func withItsLeftNeighbourGoneTheRightOneWillDo() throws {
        var workspace = strip([[1], [2], [3]])
        let slot = try #require(workspace.slot(of: window(2)))
        workspace.remove(window(2))
        workspace.remove(window(1))
        let restored = workspace.restore(window(2), to: slot, limit: 3)
        #expect(restored)
        #expect(numbers(workspace) == [[2], [3]])
    }

    @Test func aColumnThatFilledUpMeantimeGetsItAlongside() throws {
        var workspace = strip([[1], [2, 3], [4]])
        let slot = try #require(workspace.slot(of: window(3)))
        workspace.remove(window(3))
        workspace.append(window(5), width: 0.5)
        workspace.select(window(5))
        workspace.moveSelectedColumn(.left)
        _ = workspace.stackSelected(.left, limit: 2)
        #expect(numbers(workspace) == [[1], [2, 5], [4]])
        let restored = workspace.restore(window(3), to: slot, limit: 2)
        #expect(restored)
        #expect(numbers(workspace) == [[1], [2, 5], [3], [4]])
    }

    @Test func withNothingLeftThereIsNoPlace() throws {
        var workspace = strip([[1], [2]])
        let slot = try #require(workspace.slot(of: window(2)))
        workspace.remove(window(2))
        workspace.remove(window(1))
        let restored = workspace.restore(window(2), to: slot, limit: 3)
        #expect(!restored)
        #expect(workspace.windows.isEmpty)
    }

    @Test func restoringLeavesTheSelectionAlone() throws {
        var workspace = strip([[1], [2]])
        let slot = try #require(workspace.slot(of: window(2)))
        workspace.remove(window(2))
        workspace.select(window(1))
        let restored = workspace.restore(window(2), to: slot, limit: 3)
        #expect(restored)
        #expect(workspace.selection == window(1))
    }

    @Test func windowsBackUnderNewIDsAreRenamedEverywhere() {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1), to: 0, width: 0.5)
        workspaces.addTiled(window(2), to: 0, width: 0.5)
        workspaces.addFloating(window(3), to: 1)
        let renamed = workspaces.renaming([window(2): window(20), window(3): window(30)])
        #expect(renamed.spaces[0].windows == [window(1), window(20)])
        #expect(renamed.spaces[0].selection == window(20))
        #expect(renamed.floating == [window(30): 1])
    }

    @Test func slotsComeLeftToRightWithTheirWorkspace() {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1), to: 0, width: 0.5)
        workspaces.addTiled(window(2), to: 0, width: 0.5)
        workspaces.addTiled(window(3), to: 2, width: 0.5)
        let slots = workspaces.slots(of: [window(3), window(1)])
        #expect(slots.map(\.window) == [window(1), window(3)])
        #expect(slots.map(\.workspace) == [0, 2])
        #expect(slots.first?.slot.rightNeighbours == [window(2)])
    }
}
