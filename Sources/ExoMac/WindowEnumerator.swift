// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ApplicationServices
import ExoCore

@MainActor
public enum WindowEnumerator {
    /// How long one Accessibility call may block on an unresponsive app.
    private static let messagingTimeout: Float = 1.0
    /// Apps slower than this get a log line, to see who would stall a shared thread.
    private static let slowAppThreshold: Duration = .milliseconds(100)

    /// Reads every window of every running app with a user interface, on the current Space, on the
    /// main thread. Only for the "List Windows" report; window management reads through AccessibilityService.
    public static func snapshot() -> [WindowSnapshot] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let serverWindows = WindowServer.windows()
        var snapshots: [WindowSnapshot] = []
        for app in NSWorkspace.shared.runningApplications
        where app.processIdentifier != ownPID && app.activationPolicy != .prohibited {
            let started = ContinuousClock.now
            defer { logIfSlow(app, since: started) }
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
            let info = AppInfo(app)
            for window in appElement.elements(kAXWindowsAttribute) {
                guard let number = window.windowNumber else { continue }
                snapshots.append(WindowReader.snapshot(of: window, number: number, app: info, server: serverWindows[number]))
            }
        }
        return snapshots
    }

    private static func logIfSlow(_ app: NSRunningApplication, since started: ContinuousClock.Instant) {
        let elapsed = started.duration(to: .now)
        guard elapsed >= slowAppThreshold else { return }
        let name = app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)"
        let milliseconds = Int((elapsed / .milliseconds(1)).rounded())
        Log.windows.notice("slow Accessibility response: \(name, privacy: .public) took \(milliseconds) ms")
    }
}
