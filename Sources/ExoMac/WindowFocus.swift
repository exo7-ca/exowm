// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ApplicationServices
import ExoCore

public enum WindowFocus {
    /// Makes `window` its app's key window and brings that app forward without raising the app's
    /// other windows, using the SkyLight calls in PrivateAPIs.swift. `current` is the window focused now:
    /// switching between two windows of the same app needs the dedicated hand-off.
    @MainActor
    public static func focus(_ window: WindowID, element: AXRef, current: WindowID?, queues: AppQueues) {
        if let current, current.pid == window.pid, current != window {
            deactivateSameAppWindow(pid: current.pid, windowId: current.number)
            activateAndFocusSameAppWindow(pid: window.pid, windowId: window.number, windowRef: element.element)
        } else {
            focusWindow(pid: window.pid, windowId: window.number, windowRef: element.element)
        }
        queues.queue(for: window.pid).async {
            element.element.perform(kAXRaiseAction)
        }
    }
}
