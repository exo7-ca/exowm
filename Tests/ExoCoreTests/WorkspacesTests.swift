// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation
import Testing

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

@Suite("Workspaces")
struct WorkspacesTests {
    @Test func thereAreNineEmptyWorkspacesAndTheFirstIsShown() {
        let workspaces = Workspaces()
        #expect(workspaces.spaces.count == 9)
        #expect(workspaces.active == 0)
        #expect(workspaces.tiledWindows.isEmpty)
    }

    @Test func activatingRemembersThePreviousWorkspace() {
        var workspaces = Workspaces()
        workspaces.activate(3)
        #expect(workspaces.active == 3)
        #expect(workspaces.previous == 0)
        workspaces.activate(3)
        #expect(workspaces.previous == 0)
    }

    @Test func addingToAHiddenWorkspaceLeavesTheShownOneAlone() {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1), to: 0, width: 0.5)
        workspaces.addTiled(window(2), to: 4, width: 0.5)
        #expect(workspaces.current.windows == [window(1)])
        #expect(workspaces.current.selection == window(1))
        #expect(workspaces.spaces[4].selection == window(2))
        #expect(workspaces.index(of: window(2)) == 4)
    }

    @Test func sendingATiledWindowKeepsItsWidthAndSelectsItThere() {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1), to: 0, width: 0.5)
        workspaces.addTiled(window(2), to: 0, width: 2.0 / 3)
        workspaces.addTiled(window(3), to: 2, width: 0.5)
        workspaces.send(window(2), to: 2)
        #expect(workspaces.current.windows == [window(1)])
        #expect(workspaces.current.selection == window(1))
        #expect(workspaces.spaces[2].windows == [window(3), window(2)])
        #expect(workspaces.spaces[2].selection == window(2))
        #expect(workspaces.spaces[2].columns[1].width == 2.0 / 3)
    }

    @Test func sendingAFloatingWindowChangesItsWorkspace() {
        var workspaces = Workspaces()
        workspaces.addFloating(window(1), to: 0)
        workspaces.send(window(1), to: 5)
        #expect(workspaces.index(of: window(1)) == 5)
        #expect(workspaces.isFloating(window(1)))
    }

    @Test func removingFindsTheWindowWherever() {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1), to: 6, width: 0.5)
        workspaces.addFloating(window(2), to: 7)
        workspaces.remove(window(1))
        workspaces.remove(window(2))
        #expect(workspaces.index(of: window(1)) == nil)
        #expect(workspaces.index(of: window(2)) == nil)
    }

    @Test func restoringKeepsEachWindowsWorkspaceAndSendsNewOnesHome() {
        var saved = Workspaces()
        saved.addTiled(window(1), to: 0, width: 0.5)
        saved.addTiled(window(2), to: 3, width: 0.5)
        saved.addTiled(window(9), to: 3, width: 0.5)
        saved.addFloating(window(3), to: 5)
        saved.activate(3)

        let restored = saved.restored(
            tiled: [window(2), window(1), window(4), window(5)],
            floating: [window(3), window(6)],
            home: { $0 == window(5) ? 8 : nil },
            width: { _ in 0.5 }
        )
        #expect(restored.active == 3)
        #expect(restored.spaces[0].windows == [window(1)])
        #expect(restored.spaces[3].windows == [window(2), window(4)])
        #expect(restored.spaces[8].windows == [window(5)])
        #expect(restored.index(of: window(3)) == 5)
        #expect(restored.index(of: window(6)) == 3)
        #expect(restored.index(of: window(9)) == nil)
    }

    @Test func aWindowThatStartedFloatingLeavesTheStrip() {
        var saved = Workspaces()
        saved.addTiled(window(1), to: 2, width: 0.5)
        let restored = saved.restored(tiled: [], floating: [window(1)], home: { _ in nil }, width: { _ in 0.5 })
        #expect(restored.tiledWindows.isEmpty)
        #expect(restored.index(of: window(1)) == 0)
    }
}

@Suite("Saved state")
struct SavedStateTests {
    @Test func survivesAJSONRoundTrip() throws {
        var workspaces = Workspaces()
        workspaces.addTiled(window(1), to: 0, width: 0.5)
        workspaces.addFloating(window(2), to: 4)
        workspaces.activate(4)
        let state = SavedState(workspaces: workspaces, minimumWidths: [window(1): 600])
        #expect(SavedState.decode(try JSONEncoder().encode(state)) == state)
    }

    @Test func readsTheSingleWorkspaceFormatFromM3AsWorkspaceOne() throws {
        var strip = Workspace()
        strip.insert(window(1), width: 0.5)
        strip.insert(window(2), width: 1.0 / 3)
        struct Version1: Encodable {
            var version = 1
            var workspace: Workspace
            var minimumWidths: [WindowID: Double]
        }
        let data = try JSONEncoder().encode(Version1(workspace: strip, minimumWidths: [window(2): 600]))
        let state = try #require(SavedState.decode(data))
        #expect(state.workspaces.spaces[0] == strip)
        #expect(state.workspaces.active == 0)
        #expect(state.minimumWidths == [window(2): 600])
    }

    @Test func ignoresAnythingElse() {
        #expect(SavedState.decode(Data("{\"version\": 7}".utf8)) == nil)
        #expect(SavedState.decode(Data("not json".utf8)) == nil)
    }
}
