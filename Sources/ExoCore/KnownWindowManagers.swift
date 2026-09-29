// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// Other window managers that would fight exowm over window positions.
public struct KnownWindowManager: Sendable, Equatable {
    public let name: String
    /// Bundle IDs of the app, for window managers that run as apps.
    public let bundleIDs: [String]
    /// Process names, for window managers that run as bare daemons.
    public let processNames: [String]
    /// Tiling managers rearrange windows all the time, so exowm pauses while one runs. Snapping tools
    /// like Rectangle only move a window when asked (and exowm puts it back), so they just get a warning.
    public let blocksManagement: Bool
}

public enum KnownWindowManagers {
    public static let all: [KnownWindowManager] = [
        KnownWindowManager(
            name: "OmniWM", bundleIDs: ["com.barut.OmniWM", "com.barut.OmniWM.dev"], processNames: [],
            blocksManagement: true
        ),
        KnownWindowManager(name: "AeroSpace", bundleIDs: ["bobko.aerospace"], processNames: [], blocksManagement: true),
        KnownWindowManager(
            name: "Rectangle", bundleIDs: ["com.knollsoft.Rectangle"], processNames: [], blocksManagement: false
        ),
        KnownWindowManager(
            name: "Rectangle Pro", bundleIDs: ["com.knollsoft.Hookshot"], processNames: [], blocksManagement: false
        ),
        KnownWindowManager(
            name: "Amethyst", bundleIDs: ["com.amethyst.Amethyst"], processNames: [], blocksManagement: true
        ),
        KnownWindowManager(name: "yabai", bundleIDs: [], processNames: ["yabai"], blocksManagement: true),
    ]

    /// The known window managers among the running apps and processes.
    public static func running(bundleIDs: Set<String>, processNames: Set<String>) -> [KnownWindowManager] {
        all.filter { manager in
            manager.bundleIDs.contains(where: bundleIDs.contains)
                || manager.processNames.contains(where: processNames.contains)
        }
    }
}
