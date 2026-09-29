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
    /// Global coordinates: top-left origin, y pointing down (DESIGN.md §6.9).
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
        isOnScreen: Bool = true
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
    }

    public var id: WindowID { WindowID(pid: pid, number: windowID) }
}
