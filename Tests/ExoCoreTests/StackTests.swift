// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// Builds columns from nested window numbers, e.g. `[[1], [2, 3]]`, each 1/2 wide, then selects `selected`.
private func strip(_ layout: [[UInt32]], selected: UInt32) -> Workspace {
    var workspace = Workspace()
    for column in layout {
        workspace.append(window(column[0]), width: 0.5)
        for number in column.dropFirst() {
            workspace.select(window(column[0]))
            // Stacking from a new right-hand column builds the stack without other helpers.
            workspace.insert(window(number), width: 0.5)
            _ = workspace.stackSelected(.left, limit: 3)
        }
    }
    workspace.select(window(selected))
    return workspace
}

private func layout(_ workspace: Workspace) -> [[UInt32]] {
    workspace.columns.map { $0.windows.map(\.number) }
}

@Suite("Stacks")
struct StackTests {
    @Test func theFixtureBuildsStacks() {
        #expect(layout(strip([[1], [2, 3], [4]], selected: 1)) == [[1], [2, 3], [4]])
    }

    @Test func stackingMovesTheWindowToTheBottomOfTheNeighbour() {
        var workspace = strip([[1, 2], [3]], selected: 3)
        #expect(workspace.stackSelected(.left, limit: 3) == .moved)
        #expect(layout(workspace) == [[1, 2, 3]])
        #expect(workspace.selection == window(3))
    }

    @Test func stackingTakesOneWindowOutOfAStack() {
        var workspace = strip([[1], [2, 3]], selected: 3)
        #expect(workspace.stackSelected(.left, limit: 3) == .moved)
        #expect(layout(workspace) == [[1, 3], [2]])
    }

    @Test func stackingIntoAFullColumnIsRefused() {
        var workspace = strip([[1, 2, 3], [4]], selected: 4)
        #expect(workspace.stackSelected(.left, limit: 3) == .refused)
        #expect(layout(workspace) == [[1, 2, 3], [4]])
    }

    @Test func stackingAtTheEndOfTheStripDoesNothing() {
        var workspace = strip([[1], [2]], selected: 2)
        #expect(workspace.stackSelected(.right, limit: 3) == .unchanged)
        #expect(layout(workspace) == [[1], [2]])
    }

    @Test func poppingMakesANewColumnOnThatSideAsWideAsTheOldOne() {
        var workspace = strip([[1, 2], [3]], selected: 2)
        workspace.cycleSelectedWidth(forward: true, presets: [1.0 / 3, 0.5, 2.0 / 3])
        #expect(workspace.popSelected(.right) == .moved)
        #expect(layout(workspace) == [[1], [2], [3]])
        #expect(workspace.columns[1].width == 2.0 / 3)

        var leftward = strip([[1, 2], [3]], selected: 2)
        #expect(leftward.popSelected(.left) == .moved)
        #expect(layout(leftward) == [[2], [1], [3]])
    }

    @Test func poppingALoneWindowDoesNothing() {
        var workspace = strip([[1], [2]], selected: 1)
        #expect(workspace.popSelected(.right) == .unchanged)
        #expect(layout(workspace) == [[1], [2]])
    }

    @Test func movingSidewaysStacksALoneWindowAndPopsAStackedOne() {
        var workspace = strip([[1], [2]], selected: 2)
        #expect(workspace.moveSelectedWindow(.left, limit: 3) == .moved)
        #expect(layout(workspace) == [[1, 2]])
        #expect(workspace.moveSelectedWindow(.left, limit: 3) == .moved)
        #expect(layout(workspace) == [[2], [1]])
    }

    @Test func movingSidewaysIntoAFullColumnIsRefused() {
        var workspace = strip([[1, 2, 3], [4]], selected: 4)
        #expect(workspace.moveSelectedWindow(.left, limit: 3) == .refused)
    }

    @Test func movingUpAndDownReordersTheStack() {
        var workspace = strip([[1, 2, 3]], selected: 3)
        #expect(workspace.moveSelectedWindow(.up, limit: 3) == .moved)
        #expect(layout(workspace) == [[1, 3, 2]])
        #expect(workspace.moveSelectedWindow(.up, limit: 3) == .moved)
        #expect(workspace.moveSelectedWindow(.up, limit: 3) == .unchanged)
        #expect(layout(workspace) == [[3, 1, 2]])
    }

    @Test func focusUpAndDownStaysInTheColumn() {
        var workspace = strip([[1, 2], [3]], selected: 1)
        workspace.focus(.down, wrap: true)
        #expect(workspace.selection == window(2))
        workspace.focus(.down, wrap: true)
        #expect(workspace.selection == window(2))
        workspace.focus(.up, wrap: true)
        #expect(workspace.selection == window(1))
    }

    @Test func focusComingBackToAColumnReturnsToItsLastFocusedWindow() {
        var workspace = strip([[1, 2], [3]], selected: 2)
        workspace.focus(.right, wrap: false)
        #expect(workspace.selection == window(3))
        workspace.focus(.left, wrap: false)
        #expect(workspace.selection == window(2))
    }

    @Test func closingAStackedWindowKeepsTheColumn() {
        var workspace = strip([[1, 2, 3]], selected: 2)
        workspace.remove(window(2))
        #expect(layout(workspace) == [[1, 3]])
        #expect(workspace.columns[0].activeWindowForTesting == window(3))
    }

    @Test func heightNudgesKeepEachShareBetweenTenAndNinetyPercent() {
        var workspace = strip([[1, 2]], selected: 1)
        workspace.adjustSelectedHeight(by: 0.1)
        #expect(abs(share(of: 1, in: workspace) - 0.6) < 0.0001)
        for _ in 0 ..< 10 {
            workspace.adjustSelectedHeight(by: 0.1)
        }
        #expect(abs(share(of: 1, in: workspace) - 0.9) < 0.0001)
        workspace.resetSelectedHeight()
        #expect(abs(share(of: 1, in: workspace) - 0.5) < 0.0001)
    }

    @Test func balancingEvensOutTheColumn() {
        var workspace = strip([[1, 2, 3]], selected: 1)
        workspace.adjustSelectedHeight(by: 0.2)
        workspace.balanceSelectedColumn()
        #expect(abs(share(of: 1, in: workspace) - 1.0 / 3) < 0.0001)
    }

    @Test func aHeightNudgeInASingleWindowColumnDoesNothing() {
        var workspace = strip([[1]], selected: 1)
        workspace.adjustSelectedHeight(by: 0.1)
        #expect(workspace.columns[0].weights.isEmpty)
    }

    @Test func widthNudgesStayBetweenTenPercentAndFullWidth() {
        var workspace = strip([[1]], selected: 1)
        workspace.adjustSelectedWidth(by: 0.1)
        #expect(abs(workspace.columns[0].width - 0.6) < 0.0001)
        for _ in 0 ..< 10 {
            workspace.adjustSelectedWidth(by: 0.1)
        }
        #expect(workspace.columns[0].width == 1)
        for _ in 0 ..< 20 {
            workspace.adjustSelectedWidth(by: -0.1)
        }
        #expect(workspace.columns[0].width == 0.1)
    }
}

private func share(of number: UInt32, in workspace: Workspace) -> Double {
    let column = workspace.columns[workspace.columnIndex(of: window(number))!]
    let total = column.windows.reduce(0) { $0 + column.weight(of: $1) }
    return column.weight(of: window(number)) / total
}

extension Column {
    var activeWindowForTesting: WindowID? { active }
}
