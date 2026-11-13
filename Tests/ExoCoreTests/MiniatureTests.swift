// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import ExoCore
import Testing

/// The LG's visible frame below a 30-pt menu bar, as in LayoutTests.
private let lg = CGRect(x: 0, y: 30, width: 3008, height: 1662)
/// The straight strip of DESIGN.md §5: the circular one has its own tests.
private let settings = LayoutSettings(circular: false)

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

private func strip(_ widths: [Double], selected: UInt32) -> Workspace {
    var workspace = Workspace()
    for (index, width) in widths.enumerated() {
        workspace.append(window(UInt32(index + 1)), width: width)
    }
    workspace.select(window(selected))
    workspace.scrollOffset = Layout.revealOffset(for: workspace, area: lg, settings: settings)
    return workspace
}

private func close(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 0.001
}

@Suite("Switcher miniatures")
struct MiniatureTests {
    @Test func aStripThatFitsIsDrawnAtScreenScale() {
        let miniature = Miniature.of(strip([0.5, 0.5], selected: 1), area: lg, settings: settings)
        #expect(miniature.tiles.map(\.window) == [window(1), window(2)])
        #expect(close(miniature.tiles[0].frame.minX, 16.0 / 3008))
        #expect(close(miniature.tiles[0].frame.width, 1480.0 / 3008))
        #expect(close(miniature.tiles[1].frame.minX, 1512.0 / 3008))
        #expect(miniature.viewport == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test func aLongerStripShrinksAndTheViewportShowsWhatsOnScreen() {
        let miniature = Miniature.of(strip([0.5, 0.5, 0.5], selected: 3), area: lg, settings: settings)
        let span = 16 + 3 * 1480 + 3 * 16.0
        #expect(close(miniature.tiles[2].frame.maxX, (span - 16) / span))
        #expect(close(miniature.viewport.width, 3008 / span))
        #expect(close(miniature.viewport.maxX, 1))
    }

    @Test func stacksAreSplitTopToBottom() throws {
        var workspace = strip([0.5, 0.5], selected: 2)
        #expect(workspace.stackSelected(.left, limit: 3) == .moved)
        let miniature = Miniature.of(workspace, area: lg, settings: settings)
        #expect(miniature.tiles.count == 2)
        #expect(close(miniature.tiles[0].frame.minX, miniature.tiles[1].frame.minX))
        #expect(miniature.tiles[0].frame.maxY < miniature.tiles[1].frame.minY)
    }

    @Test func anEmptyWorkspaceIsJustTheScreen() {
        let miniature = Miniature.of(Workspace(), area: lg, settings: settings)
        #expect(miniature.tiles.isEmpty)
        #expect(miniature.viewport == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test func aPresentationIsLeftOut() {
        var workspace = strip([0.5, 0.5], selected: 1)
        let plain = Miniature.of(workspace, area: lg, settings: settings)
        workspace.togglePresentation()
        #expect(Miniature.of(workspace, area: lg, settings: settings) == plain)
    }

    @Test func theSwitcherKeysKeepAPresentationRunning() {
        #expect(Command.switcher(forward: true).keepsPresentation)
        #expect(CommandCatalog.entry(named: "workspace.switcher")?.defaultKey == "opt+w")
    }
}
