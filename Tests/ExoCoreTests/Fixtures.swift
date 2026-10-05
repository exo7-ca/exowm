// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation

/// A standard, resizable window of a regular app, unless told otherwise.
func makeWindow(
    id: UInt32 = 1,
    appName: String = "Test",
    title: String = "Title",
    role: String? = "AXWindow",
    subrole: String? = "AXStandardWindow",
    appIsRegular: Bool = true,
    isResizable: Bool = true,
    isMinimized: Bool = false,
    isFullscreen: Bool = false,
    level: Int? = 0,
    isOnScreen: Bool = true,
    canMinimize: Bool = true,
    canGoFullscreen: Bool? = nil
) -> WindowSnapshot {
    WindowSnapshot(
        windowID: id,
        pid: 42,
        appName: appName,
        bundleID: "com.example.test",
        appIsRegular: appIsRegular,
        role: role,
        subrole: subrole,
        title: title,
        frame: CGRect(x: 0, y: 0, width: 800, height: 600),
        isResizable: isResizable,
        isMinimized: isMinimized,
        isFullscreen: isFullscreen,
        level: level,
        isOnScreen: isOnScreen,
        canMinimize: canMinimize,
        // Like real windows: standard ones can go full screen, dialogs and panels can't.
        canGoFullscreen: canGoFullscreen ?? (subrole == "AXStandardWindow")
    )
}
