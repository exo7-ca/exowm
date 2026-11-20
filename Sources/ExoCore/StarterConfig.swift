// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

extension Config {
    /// What exowm writes to config.toml the first time it runs: every setting, commented out at its
    /// default, and two rules, Finder and System Settings floating (DESIGN.md §3.8).
    public static var starterFile: String {
        ConfigDocument.starter.toml
    }
}
