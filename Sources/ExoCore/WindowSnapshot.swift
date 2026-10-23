// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import Foundation

/// A window as exowm read it from Accessibility at one moment.
public struct WindowSnapshot: Sendable, Equatable {
    public var windowID: UInt32
    public var pid: Int32
    public var appName: String
    public var bundleID: String?
    /// The owning app has a Dock icon (activation policy "regular").
    public var appIsRegular: Bool
    public var role: String?
    public var subrole: String?
    public var title: String
    /// Global coordinates: top-left origin, y pointing down (DESIGN.md §6.10).
    public var frame: CGRect
    public var isResizable: Bool
    public var isMinimized: Bool
    public var isFullscreen: Bool
    /// The window server's stacking level: 0 for normal windows, `nil` if the window server didn't say.
    public var level: Int?
    /// Shown on the current Space, as the window server sees it. Parked windows count: they're on
    /// screen, just at its edge. Minimized windows, hidden apps' windows and windows an app made but
    /// never showed don't.
    public var isOnScreen: Bool
    /// Accessibility's AXModal: a dialog that blocks its app until it's closed.
    public var isModal: Bool
    /// Has a minimize button that works: main and document windows do, dialogs mostly don't.
    public var canMinimize: Bool
    /// Can go into native full screen: main windows can, dialogs can't.
    public var canGoFullscreen: Bool

    public init(
        windowID: UInt32,
        pid: Int32,
        appName: String,
        bundleID: String?,
        appIsRegular: Bool,
        role: String?,
        subrole: String?,
        title: String,
        frame: CGRect,
        isResizable: Bool,
        isMinimized: Bool,
        isFullscreen: Bool,
        level: Int? = 0,
        isOnScreen: Bool = true,
        isModal: Bool = false,
        canMinimize: Bool = true,
        canGoFullscreen: Bool = true
    ) {
        self.windowID = windowID
        self.pid = pid
        self.appName = appName
        self.bundleID = bundleID
        self.appIsRegular = appIsRegular
        self.role = role
        self.subrole = subrole
        self.title = title
        self.frame = frame
        self.isResizable = isResizable
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
        self.level = level
        self.isOnScreen = isOnScreen
        self.isModal = isModal
        self.canMinimize = canMinimize
        self.canGoFullscreen = canGoFullscreen
    }

    public var id: WindowID { WindowID(pid: pid, number: windowID) }
}
