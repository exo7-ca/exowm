// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation

public enum StoragePaths {
    /// Dev builds (bundle ID ending in ".dev", or unbundled runs) keep their files apart from release builds.
    public static var isDevBuild: Bool {
        Bundle.main.bundleIdentifier.map { $0.hasSuffix(".dev") } ?? true
    }

    /// `$XDG_STATE_HOME/exowm` (by default `~/.local/state/exowm`), or `exowm-dev` for dev builds.
    public static var stateDirectory: URL {
        let base: URL
        if let xdg = ProcessInfo.processInfo.environment["XDG_STATE_HOME"], xdg.hasPrefix("/") {
            base = URL(filePath: xdg, directoryHint: .isDirectory)
        } else {
            base = FileManager.default.homeDirectoryForCurrentUser
                .appending(path: ".local/state", directoryHint: .isDirectory)
        }
        return base.appending(path: isDevBuild ? "exowm-dev" : "exowm", directoryHint: .isDirectory)
    }
}
