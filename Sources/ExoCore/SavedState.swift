// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation

/// What exowm keeps in state.json across its own restarts (DESIGN.md §6.8). Window IDs only name the
/// same windows while their apps keep running; after that, windows are recognised by app and title.
public struct SavedState: Equatable, Codable, Sendable {
    /// 3 added what each display shows; version 2 files read the same way.
    public static let currentVersion = 3

    public var version = SavedState.currentVersion
    public var workspaces: Workspaces
    public var minimumWidths: [WindowID: Double]
    /// Each window's app and title, to recognise it after its app restarts and its ID changes.
    public var windows: [WindowID: SavedWindow]?
    /// The width in points last chosen for each app, by bundle ID, for rebalancing (DESIGN.md §3.16).
    public var appWidths: [String: Double]?

    public init(
        workspaces: Workspaces, minimumWidths: [WindowID: Double], windows: [WindowID: SavedWindow]? = nil,
        appWidths: [String: Double]? = nil
    ) {
        self.workspaces = workspaces
        self.minimumWidths = minimumWidths
        self.windows = windows
        self.appWidths = appWidths
    }

    /// Reads the current format, or M3's single-workspace one as workspace 1. `nil` for anything else.
    public static func decode(_ data: Data) -> SavedState? {
        let decoder = JSONDecoder()
        if var state = try? decoder.decode(SavedState.self, from: data), (2 ... currentVersion).contains(state.version) {
            state.version = currentVersion
            return state
        }
        guard let old = try? decoder.decode(Version1.self, from: data), old.version == 1 else { return nil }
        var workspaces = Workspaces()
        workspaces.current = old.workspace
        return SavedState(workspaces: workspaces, minimumWidths: old.minimumWidths)
    }

    private struct Version1: Decodable {
        var version: Int
        var workspace: Workspace
        var minimumWidths: [WindowID: Double]
    }
}
