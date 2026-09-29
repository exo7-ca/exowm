// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// What exowm keeps in state.json across its own restarts (DESIGN.md §6.8). Window IDs only name the
/// same windows while their apps keep running; restoring after an app restarts comes in M9.
public struct SavedState: Equatable, Codable, Sendable {
    public static let currentVersion = 1

    public var version = SavedState.currentVersion
    public var workspace: Workspace
    public var minimumWidths: [WindowID: Double]

    public init(workspace: Workspace, minimumWidths: [WindowID: Double]) {
        self.workspace = workspace
        self.minimumWidths = minimumWidths
    }
}
