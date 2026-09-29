// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation

/// Where exowm keeps its files (DESIGN.md §6.8). Dev builds (bundle ID ending in ".dev", or unbundled
/// runs) use `exowm-dev` folders, apart from release builds.
public enum StoragePaths {
    public static var isDevBuild: Bool {
        Bundle.main.bundleIdentifier.map { $0.hasSuffix(".dev") } ?? true
    }

    /// `$XDG_CONFIG_HOME/exowm`, by default `~/.config/exowm`.
    public static var configDirectory: URL {
        folder(environment: "XDG_CONFIG_HOME", fallback: ".config")
    }

    /// `$XDG_STATE_HOME/exowm`, by default `~/.local/state/exowm`.
    public static var stateDirectory: URL {
        folder(environment: "XDG_STATE_HOME", fallback: ".local/state")
    }

    public static var configFile: URL {
        configDirectory.appending(path: "config.toml")
    }

    public static var stateFile: URL {
        stateDirectory.appending(path: "state.json")
    }

    private static func folder(environment variable: String, fallback: String) -> URL {
        let base: URL
        if let path = ProcessInfo.processInfo.environment[variable], path.hasPrefix("/") {
            base = URL(filePath: path, directoryHint: .isDirectory)
        } else {
            base = FileManager.default.homeDirectoryForCurrentUser.appending(path: fallback, directoryHint: .isDirectory)
        }
        return base.appending(path: isDevBuild ? "exowm-dev" : "exowm", directoryHint: .isDirectory)
    }
}
