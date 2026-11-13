// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import ExoCore
import Foundation
import Testing

/// The LG's visible frame below a 30-pt menu bar, as in LayoutTests.
private let lg = CGRect(x: 0, y: 30, width: 3008, height: 1662)
/// The straight strip of DESIGN.md §5: the circular one has its own tests.
private let settings = LayoutSettings(circular: false)

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// Columns of one window each, numbered from 1; `selected` is a window number.
private func strip(_ widths: [Double], selected: UInt32) -> Workspace {
    var workspace = Workspace()
    for (index, width) in widths.enumerated() {
        workspace.append(window(UInt32(index + 1)), width: width)
    }
    workspace.select(window(selected))
    return workspace
}

private func placements(_ workspace: Workspace, minimumWidths: [WindowID: Double] = [:]) -> [WindowID: Placement] {
    var workspace = workspace
    workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: settings, minimumWidths: minimumWidths)
    return Layout.placements(for: workspace, area: lg, settings: settings, minimumWidths: minimumWidths)
}

@Suite("Centring (⌥C)")
struct CentringTests {
    @Test func theColumnGoesToTheMiddleEvenIfItsTheFirst() {
        var workspace = strip([0.5, 0.5], selected: 1)
        workspace.toggleCentered()
        let frame = placements(workspace)[window(1)]?.frame
        #expect(frame?.midX == lg.midX)
        #expect(frame?.minX == 764)
        // The neighbour is still there, half on screen.
        #expect(placements(workspace)[window(2)]?.isParked == false)
    }

    @Test func pressingAgainScrollsBackToWhereTheViewWas() {
        var workspace = strip([0.5, 0.5, 0.5], selected: 3)
        workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: settings)
        let before = workspace.scrollOffset
        workspace.toggleCentered()
        #expect(workspace.isCentered)
        workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: settings)
        #expect(workspace.scrollOffset != before)
        workspace.toggleCentered()
        #expect(!workspace.isCentered)
        #expect(workspace.scrollOffset == before)
    }

    @Test func focusingAnotherColumnEndsIt() {
        var workspace = strip([0.5, 0.5], selected: 1)
        workspace.toggleCentered()
        workspace.focus(.right, wrap: false)
        #expect(!workspace.isCentered)
    }

    @Test func movingWithinOrMovingTheColumnKeepsIt() {
        var workspace = strip([0.5, 0.5, 0.5], selected: 3)
        #expect(workspace.stackSelected(.left, limit: 3) == .moved)
        workspace.toggleCentered()
        workspace.focus(.up, wrap: false)
        #expect(workspace.isCentered)
        workspace.moveSelectedColumn(.left)
        #expect(workspace.isCentered)
    }

    @Test func aColumnWiderThanTheScreenShowsItsLeftEdge() {
        var workspace = strip([0.5, 0.5], selected: 2)
        workspace.toggleCentered()
        let frame = placements(workspace, minimumWidths: [window(2): 3200])[window(2)]?.frame
        #expect(frame?.minX == 16)
    }
}

@Suite("Presentation (⌥V)")
struct PresentationTests {
    /// Window 1 alone; windows 2 and 3 stacked; window 4 alone. Window 2 is presented.
    private func presenting() -> Workspace {
        var workspace = strip([0.5, 0.5, 0.5, 1.0 / 3], selected: 3)
        _ = workspace.stackSelected(.left, limit: 3)
        workspace.select(window(2))
        workspace.togglePresentation()
        return workspace
    }

    @Test func theWindowIsAloneInTheMiddleAtFullHeight() {
        let placements = placements(presenting())
        let presented = placements[window(2)]
        #expect(presented?.isParked == false)
        #expect(presented?.frame == CGRect(x: 515, y: 46, width: 1979, height: 1630))
        #expect(presented.map { abs($0.frame.midX - lg.midX) <= 1 } == true)
    }

    @Test func everyOtherWindowParksOnItsOwnSide() {
        let placements = placements(presenting())
        #expect(placements[window(1)]?.isParked == true)
        #expect(placements[window(1)].map { $0.frame.maxX == lg.minX + Layout.parkedSliver } == true)
        // Its stack neighbour and the columns to its right park at the right edge.
        for number: UInt32 in [3, 4] {
            #expect(placements[window(number)]?.isParked == true)
            #expect(placements[window(number)].map { $0.frame.minX == lg.maxX - Layout.parkedSliver } == true)
        }
    }

    @Test func endingItPutsEveryWindowBack() {
        var workspace = presenting()
        workspace.togglePresentation()
        var normal = strip([0.5, 0.5, 0.5, 1.0 / 3], selected: 3)
        _ = normal.stackSelected(.left, limit: 3)
        normal.select(window(2))
        #expect(placements(workspace) == placements(normal))
    }

    @Test func aLoneWindowIsPresentedToo() {
        var workspace = strip([0.5], selected: 1)
        workspace.togglePresentation()
        #expect(placements(workspace)[window(1)]?.frame.width == 1979)
    }

    @Test func selectingAnotherWindowOrClosingThisOneEndsIt() {
        var workspace = presenting()
        workspace.select(window(3))
        #expect(workspace.presented == nil)

        workspace = presenting()
        workspace.remove(window(2))
        #expect(workspace.presented == nil)
    }

    @Test func onlyItsToggleAndWorkspaceSwitchesKeepItRunning() {
        #expect(Command.togglePresentation.keepsPresentation)
        #expect(Command.switchWorkspace(2).keepsPresentation)
        #expect(Command.workspaceBackAndForth.keepsPresentation)
        #expect(!Command.focus(.right).keepsPresentation)
        #expect(!Command.centerColumn.keepsPresentation)
        #expect(!Command.sendToWorkspace(2).keepsPresentation)
    }

    @Test func neitherCentringNorPresentationIsSaved() throws {
        var workspace = presenting()
        workspace.toggleCentered()
        let decoded = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
        #expect(decoded.presented == nil)
        #expect(!decoded.isCentered)
        #expect(decoded.windows == workspace.windows)
    }
}
