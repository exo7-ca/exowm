// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ApplicationServices
import ExoCore
import Foundation
import os

/// Writes window frames through Accessibility on each app's queue. A target that arrives while an
/// earlier one is still waiting replaces it, so a slow app falls behind instead of replaying stale
/// frames (DESIGN.md §6.3, §6.5).
public final class FrameWriter: Sendable {
    public struct Outcome: Sendable {
        public let window: WindowID
        public let target: CGRect
        /// Where the window really ended up, or `nil` if it couldn't be read back.
        public let observed: CGRect?
    }

    private struct Mailbox: Sendable {
        var frames: [WindowID: (element: AXRef, frame: CGRect)] = [:]
        var isScheduled = false
    }

    private let queues: AppQueues
    private let mailboxes = OSAllocatedUnfairLock<[pid_t: Mailbox]>(initialState: [:])
    private let onOutcomes: @Sendable ([Outcome]) -> Void

    /// `onOutcomes` runs on the app's queue after each batch.
    public init(queues: AppQueues, onOutcomes: @escaping @Sendable ([Outcome]) -> Void) {
        self.queues = queues
        self.onOutcomes = onOutcomes
    }

    public func write(_ frame: CGRect, to window: WindowID, element: AXRef) {
        let needsDrain = mailboxes.withLock { mailboxes in
            mailboxes[window.pid, default: Mailbox()].frames[window] = (element, frame)
            guard mailboxes[window.pid]?.isScheduled == false else { return false }
            mailboxes[window.pid]?.isScheduled = true
            return true
        }
        if needsDrain {
            queues.queue(for: window.pid).async { self.drain(window.pid) }
        }
    }

    /// Calls `completion` on the main queue once every write queued so far has been applied.
    public func whenIdle(_ completion: @escaping @Sendable () -> Void) {
        let pids = mailboxes.withLock { Array($0.keys) }
        let group = DispatchGroup()
        for pid in pids {
            queues.queue(for: pid).async(group: group) {}
        }
        group.notify(queue: .main, execute: completion)
    }

    private func drain(_ pid: pid_t) {
        let frames = mailboxes.withLock { mailboxes in
            let frames = mailboxes[pid]?.frames ?? [:]
            mailboxes[pid] = Mailbox()
            return frames
        }
        guard !frames.isEmpty else { return }

        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        // With this on, Chromium and Electron apps animate every move (a trick from Rectangle and yabai).
        let hadEnhancedUserInterface = app.bool(Self.enhancedUserInterface) == true
        if hadEnhancedUserInterface { app.setBool(Self.enhancedUserInterface, false) }

        var outcomes: [Outcome] = []
        for (window, write) in frames {
            outcomes.append(Outcome(window: window, target: write.frame, observed: Self.apply(write.frame, to: write.element.element)))
        }

        if hadEnhancedUserInterface { app.setBool(Self.enhancedUserInterface, true) }
        onOutcomes(outcomes)
    }

    private static let enhancedUserInterface = "AXEnhancedUserInterface"

    /// Position, then size, then read back. Moving first lets the new size fit where the window is
    /// going: apps like Firefox shrink a window that would run off the bottom of the screen. If the
    /// window still isn't right, one more position–size–position pass (Rectangle's order) catches apps
    /// that shift themselves while resizing. A size the app refuses is left alone here; the controller
    /// learns minimum widths from what it reads back (DESIGN.md D11).
    private static func apply(_ frame: CGRect, to element: AXUIElement) -> CGRect? {
        element.setPosition(frame.origin)
        element.setSize(frame.size)
        var observed = element.frame
        if let current = observed, !current.isClose(to: frame) {
            element.setPosition(frame.origin)
            element.setSize(frame.size)
            element.setPosition(frame.origin)
            observed = element.frame
        }
        return observed
    }
}
