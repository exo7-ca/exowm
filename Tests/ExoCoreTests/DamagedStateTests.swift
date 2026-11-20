// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation
import Testing

private func window(_ number: UInt32) -> WindowID {
    WindowID(pid: 1, number: number)
}

/// A saved layout as JSON, with `change` applied to it.
private func damaged(_ change: (inout [String: Any]) -> Void) throws -> SavedState? {
    var workspaces = Workspaces()
    workspaces.addTiled(window(1), to: 0, width: 0.5)
    workspaces.addTiled(window(2), to: 0, width: 0.5)
    workspaces.addFloating(window(3), to: 2)
    let data = try JSONEncoder().encode(SavedState(workspaces: workspaces, minimumWidths: [:]))
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var inner = try #require(json["workspaces"] as? [String: Any])
    change(&inner)
    json["workspaces"] = inner
    return SavedState.decode(try JSONSerialization.data(withJSONObject: json))
}

@Suite("A damaged saved layout")
struct DamagedStateTests {
    @Test func outOfRangeWorkspacesAreDropped() throws {
        let state = try #require(try damaged {
            $0["active"] = 42
            $0["previous"] = -3
            $0["floating"] = [["pid": 1, "number": 3], 17]
        })
        let workspaces = state.workspaces
        #expect(workspaces.active == 0)
        #expect(workspaces.previous == nil)
        #expect(workspaces.floating.isEmpty)
        let restored = workspaces.restored(tiled: [window(1), window(2), window(4)], floating: [window(3)], home: { _ in nil }, width: { _ in 0.5 })
        #expect(restored.spaces[0].windows == [window(1), window(2), window(4)])
        #expect(restored.floating[window(3)] == 0)
    }

    @Test func anyNumberOfWorkspacesBecomesNine() throws {
        let spaces = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(Workspaces())) as? [String: Any])["spaces"] as? [Any]
        let many = try #require(try damaged { $0["spaces"] = (spaces ?? []) + (spaces ?? []) })
        #expect(many.workspaces.spaces.count == Workspaces.count)
        let few = try #require(try damaged { $0["spaces"] = Array((spaces ?? []).prefix(2)) })
        #expect(few.workspaces.spaces.count == Workspaces.count)
        _ = few.workspaces.restored(tiled: [window(1)], floating: [], home: { _ in 8 }, width: { _ in 0.5 })
    }

    @Test func emptyColumnsAndStrangeWidthsAreCleanedUp() throws {
        let state = try #require(try damaged { inner in
            var spaces = inner["spaces"] as? [[String: Any]] ?? []
            var first = spaces[0]
            var columns = first["columns"] as? [[String: Any]] ?? []
            columns[0]["width"] = 7.5
            columns.append(["windows": [], "width": 0.5, "weights": []])
            first["columns"] = columns
            first["selection"] = ["pid": 9, "number": 99]
            spaces[0] = first
            inner["spaces"] = spaces
        })
        let workspace = state.workspaces.spaces[0]
        #expect(workspace.columns.count == 2)
        #expect(workspace.columns[0].width == 1)
        #expect(workspace.selection == window(1))
    }
}
