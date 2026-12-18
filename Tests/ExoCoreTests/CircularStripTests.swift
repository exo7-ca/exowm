// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import ExoCore
import Testing

private let lg = CGRect(x: 0, y: 30, width: 3008, height: 1662)
private let circular = LayoutSettings()

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// Columns of half the screen numbered from 1, the `selected`-th (zero-based) selected and revealed.
private func strip(_ count: Int, selected: Int, settings: LayoutSettings = circular) -> Workspace {
    var workspace = Workspace()
    for index in 0 ..< count {
        workspace.append(window(UInt32(index + 1)), width: 0.5)
    }
    workspace.select(window(UInt32(selected + 1)))
    workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: settings)
    return workspace
}

private func moved(_ workspace: Workspace, to selected: Int, settings: LayoutSettings = circular) -> Workspace {
    var workspace = workspace
    workspace.select(window(UInt32(selected + 1)))
    workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: settings)
    return workspace
}

private func frames(_ workspace: Workspace, settings: LayoutSettings = circular) -> [WindowID: CGRect] {
    Layout.frames(for: workspace, area: lg, settings: settings)
}

private func isOnScreen(_ frame: CGRect?) -> Bool {
    frame.map { $0.minX >= lg.minX && $0.maxX <= lg.maxX } == true
}

@Suite("Circular strip")
struct CircularStripTests {
    @Test func pastTheLastColumnTheFirstComesInFromTheRight() {
        // Walked there from the first column, as ⌥→ does: jumping straight there goes the short way.
        let atTheEnd = moved(moved(moved(strip(4, selected: 0), to: 1), to: 2), to: 3)
        let before = frames(atTheEnd)
        #expect(isOnScreen(before[window(3)]))
        #expect(isOnScreen(before[window(4)]))
        let wrapped = moved(atTheEnd, to: 0)
        let after = frames(wrapped)
        #expect(isOnScreen(after[window(4)]))
        #expect(isOnScreen(after[window(1)]))
        // The strip carried on scrolling right: the last column moved left, the first sits after it.
        #expect(after[window(4)]!.minX < before[window(4)]!.minX)
        #expect(after[window(1)]!.minX > after[window(4)]!.minX)
    }

    @Test func goingLeftFromTheFirstColumnTheLastComesInFromTheLeft() {
        let wrapped = moved(strip(4, selected: 0), to: 3)
        let after = frames(wrapped)
        #expect(isOnScreen(after[window(4)]))
        #expect(isOnScreen(after[window(1)]))
        #expect(after[window(4)]!.minX < after[window(1)]!.minX)
    }

    @Test func goingRoundAndRoundKeepsTheOffsetWithinOneTurn() {
        var workspace = strip(5, selected: 0)
        for step in 1 ... 12 {
            workspace = moved(workspace, to: step % 5)
            #expect(workspace.scrollOffset >= 0)
            #expect(workspace.scrollOffset < 5 * 1496)
            #expect(isOnScreen(frames(workspace)[window(UInt32(step % 5 + 1))]))
        }
    }

    @Test func columnsOffScreenWaitOnBothSides() {
        let after = frames(strip(6, selected: 2))
        let left = after.values.filter { $0.maxX <= lg.minX }.count
        let right = after.values.filter { $0.minX >= lg.maxX }.count
        #expect(left >= 1)
        #expect(right >= 1)
    }

    @Test func atEitherEndTheOtherEndWaitsPastIt() {
        // The one column off the screen is exactly halfway round the ring either way.
        var workspace = Workspace()
        for (index, width) in [0.75, 0.5, 0.5].enumerated() {
            workspace.append(window(UInt32(index + 1)), width: width)
        }
        workspace.select(window(1))
        workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: circular)
        for step in [1, 2] { workspace = moved(workspace, to: step) }
        #expect(frames(workspace)[window(1)]!.minX >= lg.maxX)
        let wrapped = frames(moved(workspace, to: 0))
        #expect(isOnScreen(wrapped[window(1)]))
        #expect(wrapped[window(2)]!.minX >= lg.maxX)
        // And back at the start, the last column waits on the left.
        for step in [1, 0] { workspace = moved(workspace, to: step) }
        #expect(frames(workspace)[window(3)]!.maxX <= lg.minX)
    }

    @Test func aStripThatFitsDoesntScroll() {
        let workspace = moved(strip(2, selected: 1), to: 0)
        #expect(workspace.scrollOffset == 0)
        #expect(Layout.ringLength(for: workspace, area: lg, settings: circular) == nil)
        let length = Layout.ringLength(for: strip(3, selected: 0), area: lg, settings: circular)
        #expect(length == Double(3 * 1480 + 3 * 16))
    }

    @Test func withoutItTheStripRewindsAsBefore() {
        let line = LayoutSettings(circular: false)
        let wrapped = moved(strip(4, selected: 3, settings: line), to: 0, settings: line)
        #expect(wrapped.scrollOffset == 0)
        #expect(Layout.ringLength(for: wrapped, area: lg, settings: line) == nil)
    }

    @Test func itsOnUnlessTheConfigTurnsItOff() throws {
        let (config, warnings) = try Config.parse("[layout]\ncircular = false\n")
        #expect(!config.layout.circular)
        #expect(warnings.isEmpty)
        #expect(LayoutSettings().circular)
    }
}

@Suite("Moving round the ring")
struct RingMovesTests {
    private func strip(_ count: Int, selected: Int) -> Workspace {
        var workspace = Workspace()
        for index in 0 ..< count {
            workspace.append(window(UInt32(index + 1)), width: 0.5)
        }
        workspace.select(window(UInt32(selected + 1)))
        return workspace
    }

    private func order(_ workspace: Workspace) -> [UInt32] {
        workspace.columns.map { $0.windows[0].number }
    }

    @Test func theLastColumnMovesPastTheFirst() {
        var workspace = strip(4, selected: 3)
        workspace.moveSelectedColumn(.right, wrap: true)
        #expect(order(workspace) == [1, 4, 2, 3])
        workspace = strip(4, selected: 3)
        workspace.moveSelectedColumn(.right)
        #expect(order(workspace) == [1, 2, 3, 4])
    }

    @Test func theFirstColumnMovesPastTheLast() {
        var workspace = strip(4, selected: 0)
        workspace.moveSelectedColumn(.left, wrap: true)
        #expect(order(workspace) == [2, 3, 1, 4])
        var two = strip(2, selected: 1)
        two.moveSelectedColumn(.right, wrap: true)
        #expect(order(two) == [2, 1])
    }

    @Test func theLastWindowStacksIntoTheFirstColumn() {
        var workspace = strip(3, selected: 2)
        #expect(workspace.stackSelected(.right, limit: 3, wrap: true) == .moved)
        #expect(workspace.columns.map(\.windows) == [[window(1), window(3)], [window(2)]])
        var lone = strip(3, selected: 0)
        #expect(lone.moveSelectedWindow(.left, limit: 3, wrap: true) == .moved)
        #expect(lone.columns.last?.windows == [window(3), window(1)])
        var straight = strip(3, selected: 2)
        #expect(straight.stackSelected(.right, limit: 3) == .unchanged)
    }
}

@Suite("Round the ring with three columns")
struct ThreeColumnRingTests {
    /// Three half-width columns: the one off screen sits exactly halfway round the ring from the
    /// middle of the screen.
    private func walked(_ steps: [Int]) -> Workspace {
        var workspace = Workspace()
        for index in 0 ..< 3 {
            workspace.append(window(UInt32(index + 1)), width: 0.5)
        }
        for step in steps {
            workspace.select(window(UInt32(step + 1)))
            workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: circular)
        }
        return workspace
    }

    @Test func goingRightFromTheLastColumnTheFirstComesInOnTheRight() {
        let before = frames(walked([0, 1, 2]))
        let after = frames(walked([0, 1, 2, 0]))
        #expect(after[window(3)]!.minX < before[window(3)]!.minX)
        #expect(isOnScreen(after[window(3)]))
        #expect(isOnScreen(after[window(1)]))
        #expect(after[window(1)]!.minX > after[window(3)]!.minX)
    }

    @Test func goingLeftFromTheFirstColumnTheLastComesInOnTheLeft() {
        let after = frames(walked([2, 1, 0, 2]))
        #expect(isOnScreen(after[window(3)]))
        #expect(isOnScreen(after[window(1)]))
        #expect(after[window(3)]!.minX < after[window(1)]!.minX)
    }

    @Test func theColumnOffScreenWaitsWhereTheFocusIsHeading() {
        for steps in [[0, 1, 2], [0, 1], [2, 0]] {
            let off = frames(walked(steps)).values.filter { !isOnScreen($0) }
            #expect(off.count == 1 && off[0].minX >= lg.maxX, "\(steps)")
        }
        for steps in [[2, 1, 0], [2, 1], [0, 2]] {
            let off = frames(walked(steps)).values.filter { !isOnScreen($0) }
            #expect(off.count == 1 && off[0].maxX <= lg.minX, "\(steps)")
        }
    }

    @Test func goingRoundAndRoundKeepsTheOrder() {
        for steps in [[0, 1, 2, 0, 1, 2, 0], [0, 2, 1, 0, 2, 1]] {
            let workspace = walked(steps)
            let laidOut = frames(workspace)
            let selected = workspace.selection!
            #expect(isOnScreen(laidOut[selected]), "\(steps)")
        }
    }
}
