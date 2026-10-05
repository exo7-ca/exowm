// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ApplicationServices
import ExoCore

/// The facts about an app that go into its windows' snapshots; safe to hand to the app's queue.
struct AppInfo: Sendable {
    let pid: pid_t
    let name: String
    let bundleID: String?
    let isRegular: Bool

    @MainActor
    init(_ app: NSRunningApplication) {
        pid = app.processIdentifier
        name = app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)"
        bundleID = app.bundleIdentifier
        isRegular = app.activationPolicy == .regular
    }
}

enum WindowReader {
    /// Reads a window's attributes. Every read is a round trip to the app, so call this off the main thread.
    /// `server`: what the window server says about it; a window it doesn't know isn't on screen.
    static func snapshot(of element: AXUIElement, number: UInt32, app: AppInfo, server: ServerWindow?) -> WindowSnapshot {
        WindowSnapshot(
            windowID: number,
            pid: app.pid,
            appName: app.name,
            bundleID: app.bundleID,
            appIsRegular: app.isRegular,
            role: element.string(kAXRoleAttribute),
            subrole: element.string(kAXSubroleAttribute),
            title: element.string(kAXTitleAttribute) ?? "",
            frame: element.frame ?? .zero,
            isResizable: element.isSettable(kAXSizeAttribute),
            isMinimized: element.bool(kAXMinimizedAttribute) ?? false,
            isFullscreen: element.bool("AXFullScreen") ?? false,
            level: server?.level,
            isOnScreen: server?.isOnScreen ?? false,
            isModal: element.bool(kAXModalAttribute) ?? false,
            canMinimize: element.element(kAXMinimizeButtonAttribute).map { $0.bool(kAXEnabledAttribute) ?? true } ?? false,
            canGoFullscreen: element.isSettable("AXFullScreen")
        )
    }
}
