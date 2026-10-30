// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import ExoCore
import Foundation
import Testing

private let laptop = DisplayID("laptop")
private let office = DisplayID("office")

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// Two columns on workspace 1, one on workspace 6, the laptop and an office display side by side.
private func atTheOffice() -> Workspaces {
    var workspaces = Workspaces()
    workspaces.addTiled(window(1), to: 0, width: 0.5)
    workspaces.addTiled(window(2), to: 0, width: 0.3333)
    workspaces.addTiled(window(3), to: 5, width: 0.5)
    workspaces.setDisplays([laptop, office])
    return workspaces
}

@Suite("Full-width mode")
struct FullWidthTests {
    @Test func everyColumnShowsFullWidthWhileItsOwnWidthStays() {
        let workspace = atTheOffice().spaces[0]
        #expect(workspace.widened().columns.map(\.width) == [1, 1])
        #expect(workspace.columns.map(\.width) == [0.5, 0.3333])
        #expect(workspace.widened().windows == workspace.windows)
    }

    @Test func itBelongsToTheFocusedDisplayAndItsWorkspaces() {
        var workspaces = atTheOffice()
        workspaces.activate(5)
        workspaces.toggleFullWidth()
        #expect(workspaces.fullWidth == [office])
        #expect(workspaces.isFullWidth(5))
        #expect(workspaces.isFullWidth(7))
        #expect(!workspaces.isFullWidth(0))
        workspaces.toggleFullWidth()
        #expect(workspaces.fullWidth.isEmpty)
    }

    @Test func aDisplayRemembersItAcrossRestartsAndUnplugging() throws {
        var workspaces = atTheOffice()
        workspaces.activate(5)
        workspaces.toggleFullWidth()
        let state = SavedState(workspaces: workspaces, minimumWidths: [:])
        var saved = try #require(SavedState.decode(JSONEncoder().encode(state))).workspaces
        saved = saved.restored(tiled: [window(1), window(2), window(3)], floating: [], home: { _ in nil }, width: { _ in 0.5 })
        saved.setDisplays([laptop])
        #expect(!saved.isFullWidth(5))
        saved.setDisplays([laptop, office])
        #expect(saved.isFullWidth(5))
    }

    @Test func aColumnCardStacksItsWindowsByTheirHeights() {
        var column = Column(windows: [window(1), window(2)], width: 0.5)
        column.weights[window(1)] = 3
        let tiles = Miniature.of(column).tiles
        #expect(tiles.map(\.window) == [window(1), window(2)])
        #expect(tiles[0].frame.height > 2 * tiles[1].frame.height)
        #expect(tiles[1].frame.maxY.isApproximately(1))
    }

    @Test func theNewKeys() {
        #expect(CommandCatalog.entry(named: "column.switcher")?.defaultKey == "opt+tab")
        #expect(CommandCatalog.entry(named: "column.switcher-back")?.defaultKey == "opt+shift+tab")
        #expect(CommandCatalog.entry(named: "width.full-display")?.defaultKey == "ctrl+opt+f")
        #expect(CommandCatalog.entry(named: "column.switcher")?.group == "Focus")
        #expect(CommandCatalog.entry(named: "width.full-display")?.group == "Size")
        #expect(CommandCatalog.clashes(overrides: [:]).isEmpty)
    }
}

private extension CGFloat {
    func isApproximately(_ other: CGFloat) -> Bool {
        abs(self - other) < 0.0001
    }
}
