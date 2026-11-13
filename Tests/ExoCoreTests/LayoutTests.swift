// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import ExoCore
import Testing

/// The LG's visible frame below a 30-pt menu bar, as in the worked example of DESIGN.md §5.
private let lg = CGRect(x: 0, y: 30, width: 3008, height: 1662)
/// The straight strip of DESIGN.md §5: the circular one has its own tests.
private let settings = LayoutSettings(circular: false)

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// Columns numbered from 1, one window each; `selected` is a zero-based column index.
private func workspace(widths: [Double], selected: Int?) -> Workspace {
    var workspace = Workspace()
    for (index, width) in widths.enumerated() {
        workspace.append(window(UInt32(index + 1)), width: width)
    }
    if let selected {
        workspace.select(window(UInt32(selected + 1)))
    }
    return workspace
}

private func revealed(_ workspace: Workspace, settings: LayoutSettings = settings) -> Workspace {
    var workspace = workspace
    workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: settings)
    return workspace
}

@Suite("Layout")
struct LayoutTests {
    @Test func columnWidthsFillTheScreenIncludingGaps() {
        #expect(Layout.columnWidth(0.5, areaWidth: 3008, gap: 16) == 1480)
        #expect(Layout.columnWidth(1, areaWidth: 3008, gap: 16) == 2976)
    }

    @Test func twoHalfColumnsSitSideBySide() {
        let placements = Layout.placements(for: workspace(widths: [0.5, 0.5], selected: 0), area: lg, settings: settings)
        #expect(placements[window(1)] == Placement(frame: CGRect(x: 16, y: 46, width: 1480, height: 1630), isParked: false))
        #expect(placements[window(2)] == Placement(frame: CGRect(x: 1512, y: 46, width: 1480, height: 1630), isParked: false))
    }

    @Test func aColumnPastTheRightEdgeIsParkedAsASliver() {
        let placements = Layout.placements(
            for: workspace(widths: [0.5, 0.5, 1.0 / 3], selected: 0), area: lg, settings: settings
        )
        #expect(placements[window(3)] == Placement(frame: CGRect(x: 3007, y: 46, width: 981, height: 1630), isParked: true))
    }

    @Test func stripFramesRunPastTheScreenEdgesUntilParked() throws {
        let frames = Layout.frames(for: workspace(widths: [0.5, 0.5, 1.0 / 3], selected: 0), area: lg, settings: settings)
        let third = try #require(frames[window(3)])
        #expect(third == CGRect(x: 3008, y: 46, width: 981, height: 1630))
        #expect(Layout.placement(third, area: lg) == Placement(frame: CGRect(x: 3007, y: 46, width: 981, height: 1630), isParked: true))

        let offLeft = CGRect(x: -2000, y: 46, width: 981, height: 1630)
        #expect(Layout.placement(offLeft, area: lg).frame.minX == -980)
        let partlyShown = CGRect(x: -500, y: 46, width: 981, height: 1630)
        #expect(Layout.placement(partlyShown, area: lg) == Placement(frame: partlyShown, isParked: false))
    }

    @Test func revealScrollsJustEnoughToShowTheFocusedColumn() {
        let strip = revealed(workspace(widths: [0.5, 0.5, 1.0 / 3], selected: 2))
        #expect(abs(strip.scrollOffset - 997.33) < 0.01)

        let placements = Layout.placements(for: strip, area: lg, settings: settings)
        #expect(placements[window(3)]?.frame.maxX == 2992)
        #expect(placements[window(1)]?.frame.minX == -981)
        #expect(placements[window(1)]?.isParked == false)
    }

    @Test func noScrollingWhileTheStripFits() {
        let strip = revealed(workspace(widths: [1.0 / 3, 1.0 / 3], selected: 1))
        #expect(strip.scrollOffset == 0)
    }

    @Test func columnsLeftOfTheViewportParkAtTheLeftEdge() {
        let strip = revealed(workspace(widths: [0.5, 0.5, 0.5, 0.5], selected: 3))
        let placements = Layout.placements(for: strip, area: lg, settings: settings)
        #expect(placements[window(1)] == Placement(frame: CGRect(x: -1479, y: 46, width: 1480, height: 1630), isParked: true))
        #expect(placements[window(2)]?.isParked == true)
        #expect(placements[window(3)]?.frame.minX == 16)
        #expect(placements[window(4)]?.frame.minX == 1512)
    }

    @Test func closingTheLastColumnDoesNotLeaveEmptySpaceAtTheEnd() {
        var strip = revealed(workspace(widths: [0.5, 0.5, 0.5, 0.5], selected: 3))
        strip.remove(window(4))
        strip = revealed(strip)
        #expect(strip.scrollOffset == 1496)
        let placements = Layout.placements(for: strip, area: lg, settings: settings)
        #expect(placements[window(2)]?.frame.minX == 16)
        #expect(placements[window(3)]?.frame.minX == 1512)
    }

    @Test func aSingleWindowFillsTheWorkingArea() {
        let placements = Layout.placements(for: workspace(widths: [1.0 / 3], selected: 0), area: lg, settings: settings)
        #expect(placements[window(1)] == Placement(frame: CGRect(x: 16, y: 46, width: 2976, height: 1630), isParked: false))
    }

    @Test func singleWindowFillCanBeTurnedOff() {
        var noFill = settings
        noFill.singleWindowFill = false
        let placements = Layout.placements(for: workspace(widths: [1.0 / 3], selected: 0), area: lg, settings: noFill)
        #expect(placements[window(1)]?.frame == CGRect(x: 16, y: 46, width: 981, height: 1630))
    }

    @Test func aWindowThatRefusesToNarrowWidensItsColumnAndPushesTheNextOne() {
        let laptop = CGRect(x: 0, y: 33, width: 1728, height: 1084)
        let strip = workspace(widths: [1.0 / 3, 0.5], selected: 0)
        let placements = Layout.placements(for: strip, area: laptop, settings: settings, minimumWidths: [window(1): 700])
        #expect(placements[window(1)]?.frame == CGRect(x: 16, y: 49, width: 700, height: 1052))
        #expect(placements[window(2)]?.frame.minX == 732)
    }

    @Test func aMinimumBelowThePresetChangesNothing() {
        let strip = workspace(widths: [0.5, 0.5], selected: 0)
        let placements = Layout.placements(for: strip, area: lg, settings: settings, minimumWidths: [window(1): 300])
        #expect(placements[window(1)]?.frame.width == 1480)
        #expect(placements[window(2)]?.frame.minX == 1512)
    }

    @Test func revealAccountsForLearnedMinimumWidths() {
        let strip = workspace(widths: [0.5, 0.5], selected: 1)
        let offset = Layout.revealOffset(for: strip, area: lg, settings: settings, minimumWidths: [window(1): 1600])
        #expect(offset == 120)
    }

    @Test func aStackSharesTheColumnHeightWithGapsBetweenWindows() {
        var strip = workspace(widths: [0.5, 0.5], selected: 1)
        _ = strip.stackSelected(.left, limit: 3)
        strip.insert(window(3), width: 0.5)
        _ = strip.stackSelected(.left, limit: 3)
        let placements = Layout.placements(for: strip, area: lg, settings: settings)
        // Three windows in 1662 − 4 × 16 = 1598 pt: 532.67 each, edges rounded so the gaps stay 16 pt.
        #expect(placements[window(1)]?.frame == CGRect(x: 16, y: 46, width: 1480, height: 533))
        #expect(placements[window(2)]?.frame == CGRect(x: 16, y: 595, width: 1480, height: 532))
        #expect(placements[window(3)]?.frame == CGRect(x: 16, y: 1143, width: 1480, height: 533))
    }

    @Test func heightWeightsSplitAStackUnevenly() {
        var strip = workspace(widths: [0.5, 0.5], selected: 1)
        _ = strip.stackSelected(.left, limit: 3)
        strip.select(window(1))
        strip.adjustSelectedHeight(by: 1.0 / 6)
        let placements = Layout.placements(for: strip, area: lg, settings: settings)
        // Shares of 2/3 and 1/3 of 1662 − 3 × 16 = 1614 pt.
        #expect(placements[window(1)]?.frame.height == 1076)
        #expect(placements[window(2)]?.frame == CGRect(x: 16, y: 1138, width: 1480, height: 538))
    }

    @Test func aParkedStackKeepsItsHeightsSoUnparkingOnlyMovesIt() {
        var strip = workspace(widths: [0.5, 0.5, 0.5, 0.5], selected: 1)
        _ = strip.stackSelected(.left, limit: 3)
        strip.select(window(4))
        strip = revealed(strip)
        let placements = Layout.placements(for: strip, area: lg, settings: settings)
        #expect(placements[window(1)] == Placement(frame: CGRect(x: -1479, y: 46, width: 1480, height: 807), isParked: true))
        #expect(placements[window(2)] == Placement(frame: CGRect(x: -1479, y: 869, width: 1480, height: 807), isParked: true))
    }

    @Test func centerRevealCentresTheFocusedColumnAsFarAsTheStripAllows() {
        var center = settings
        center.reveal = .center
        let second = workspace(widths: [0.5, 0.5, 0.5, 0.5], selected: 1)
        // Column 2 starts at 1496 and is 1480 wide; centring it in 2976 pt of room scrolls by 748.
        #expect(Layout.revealOffset(for: second, area: lg, settings: center) == 748)
        #expect(Layout.revealOffset(for: workspace(widths: [0.5, 0.5, 0.5, 0.5], selected: 0), area: lg, settings: center) == 0)
        #expect(Layout.revealOffset(for: workspace(widths: [0.5, 0.5, 0.5, 0.5], selected: 3), area: lg, settings: center) == 2992)
    }

    @Test func outerGapShrinksTheWorkingArea() {
        var padded = settings
        padded.outerGap = 8
        let placements = Layout.placements(for: workspace(widths: [0.5, 0.5], selected: 0), area: lg, settings: padded)
        #expect(placements[window(1)]?.frame == CGRect(x: 24, y: 54, width: 1472, height: 1614))
    }
}
