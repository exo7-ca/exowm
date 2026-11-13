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
