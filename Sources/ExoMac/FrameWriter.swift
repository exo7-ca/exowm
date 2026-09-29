// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ApplicationServices
import ExoCore
import Foundation
import os

/// Writes window frames through Accessibility on each app's queue. A target that arrives while an
/// earlier one is still waiting replaces it, so a slow app falls behind instead of replaying stale
/// frames (DESIGN.md §6.3, §6.5), and skips animation steps it can't keep up with (§6.6).
public final class FrameWriter: Sendable {
    public struct Outcome: Sendable {
        public let window: WindowID
        public let target: CGRect
        /// Where the window really ended up, or `nil` if it couldn't be read back.
        public let observed: CGRect?
    }

    private enum Write: Sendable {
        /// Position and size, read back and reported.
        case frame(CGRect)
        /// Position only, and not read back: an animation step.
        case origin(CGPoint)
    }

    private struct Mailbox: Sendable {
        var writes: [WindowID: (element: AXRef, write: Write)] = [:]
        var isScheduled = false
    }

    private let queues: AppQueues
    private let mailboxes = OSAllocatedUnfairLock<[pid_t: Mailbox]>(initialState: [:])
    /// Apps that had AXEnhancedUserInterface on at their last resize.
    private let enhancedApps = OSAllocatedUnfairLock<Set<pid_t>>(initialState: [])
    private let onOutcomes: @Sendable ([Outcome]) -> Void

    /// `onOutcomes` runs on the app's queue after each batch.
    public init(queues: AppQueues, onOutcomes: @escaping @Sendable ([Outcome]) -> Void) {
        self.queues = queues
        self.onOutcomes = onOutcomes
    }

    public func write(_ frame: CGRect, to window: WindowID, element: AXRef) {
        enqueue(.frame(frame), to: window, element: element)
    }

    /// Moves a window without resizing it or reading it back: one step of an animation. A frame
    /// still waiting to be written keeps its size and takes this position.
    public func move(_ window: WindowID, to origin: CGPoint, element: AXRef) {
        enqueue(.origin(origin), to: window, element: element)
    }

    private func enqueue(_ write: Write, to window: WindowID, element: AXRef) {
        let needsDrain = mailboxes.withLock { mailboxes in
            var mailbox = mailboxes[window.pid] ?? Mailbox()
            if case let .origin(origin) = write, case let .frame(pending)? = mailbox.writes[window]?.write {
                mailbox.writes[window] = (element, .frame(CGRect(origin: origin, size: pending.size)))
            } else {
                mailbox.writes[window] = (element, write)
            }
            let needsDrain = !mailbox.isScheduled
            mailbox.isScheduled = true
            mailboxes[window.pid] = mailbox
            return needsDrain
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
        let writes = mailboxes.withLock { mailboxes in
            let writes = mailboxes[pid]?.writes ?? [:]
            mailboxes[pid] = Mailbox()
            return writes
        }
        guard !writes.isEmpty else { return }

        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        // With this on, Chromium and Electron apps animate every move (a trick from Rectangle and yabai).
        // Reading it costs a round trip, so animation steps go by what the last resize found.
        let resizes = writes.values.contains { if case .frame = $0.write { true } else { false } }
        let hadEnhancedUserInterface: Bool
        if resizes {
            hadEnhancedUserInterface = app.bool(Self.enhancedUserInterface) == true
            enhancedApps.withLock { apps in
                if hadEnhancedUserInterface { apps.insert(pid) } else { apps.remove(pid) }
            }
        } else {
            hadEnhancedUserInterface = enhancedApps.withLock { $0.contains(pid) }
        }
        if hadEnhancedUserInterface { app.setBool(Self.enhancedUserInterface, false) }

        var outcomes: [Outcome] = []
        for (window, pending) in writes {
            switch pending.write {
            case let .frame(frame):
                outcomes.append(Outcome(window: window, target: frame, observed: Self.apply(frame, to: pending.element.element)))
            case let .origin(origin):
                pending.element.element.setPosition(origin)
            }
        }

        if hadEnhancedUserInterface { app.setBool(Self.enhancedUserInterface, true) }
        if !outcomes.isEmpty { onOutcomes(outcomes) }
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
