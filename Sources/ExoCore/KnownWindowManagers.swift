// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// Other window managers that would fight exowm over window positions.
public struct KnownWindowManager: Sendable, Equatable {
    public let name: String
    /// Bundle IDs of the app, for window managers that run as apps.
    public let bundleIDs: [String]
    /// Process names, for window managers that run as bare daemons.
    public let processNames: [String]
}

public enum KnownWindowManagers {
    public static let all: [KnownWindowManager] = [
        KnownWindowManager(name: "OmniWM", bundleIDs: ["com.barut.OmniWM", "com.barut.OmniWM.dev"], processNames: []),
        KnownWindowManager(name: "AeroSpace", bundleIDs: ["bobko.aerospace"], processNames: []),
        KnownWindowManager(name: "Rectangle", bundleIDs: ["com.knollsoft.Rectangle"], processNames: []),
        KnownWindowManager(name: "Rectangle Pro", bundleIDs: ["com.knollsoft.Hookshot"], processNames: []),
        KnownWindowManager(name: "Amethyst", bundleIDs: ["com.amethyst.Amethyst"], processNames: []),
        KnownWindowManager(name: "yabai", bundleIDs: [], processNames: ["yabai"]),
    ]

    /// Names of the known window managers among the running apps and processes.
    public static func running(bundleIDs: Set<String>, processNames: Set<String>) -> [String] {
        all.filter { manager in
            manager.bundleIDs.contains(where: bundleIDs.contains)
                || manager.processNames.contains(where: processNames.contains)
        }
        .map(\.name)
    }
}
