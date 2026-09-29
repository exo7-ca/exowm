// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation
import OSLog

/// exowm's log channels. Stream them with `make logs`.
public enum Log {
    public static let subsystem = Bundle.main.bundleIdentifier ?? "com.jfboily.exowm.dev"
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let windows = Logger(subsystem: subsystem, category: "windows")
    public static let layout = Logger(subsystem: subsystem, category: "layout")
    public static let ax = Logger(subsystem: subsystem, category: "ax")
    public static let focus = Logger(subsystem: subsystem, category: "focus")
}
