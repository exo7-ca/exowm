// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import CoreGraphics

/// What the window server itself says, as opposed to what apps report through Accessibility.
public enum WindowServer {
    /// The stacking level of every window, in one call. No permission needed (DESIGN.md §6.4).
    public static func levels() -> [UInt32: Int] {
        let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        var levels: [UInt32: Int] = [:]
        for window in info {
            if let number = window[kCGWindowNumber as String] as? Int, let level = window[kCGWindowLayer as String] as? Int {
                levels[UInt32(number)] = level
            }
        }
        return levels
    }

    public static func level(of window: UInt32) -> Int? {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]]
        return info?.first?[kCGWindowLayer as String] as? Int
    }
}

@MainActor
public enum ScreenGeometry {
    /// The main display's visible frame (below the menu bar, beside the Dock), in global
    /// top-left-origin coordinates like Accessibility uses (DESIGN.md §6.9).
    public static func workingArea() -> CGRect? {
        guard let screen = NSScreen.screens.first else { return nil }
        let visible = screen.visibleFrame
        return CGRect(x: visible.minX, y: screen.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
    }
}
