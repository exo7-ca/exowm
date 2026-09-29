// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation
import os

/// One serial queue per app for everything exowm asks that app through Accessibility,
/// so a slow or frozen app only ever blocks its own work (DESIGN.md §6.3).
public final class AppQueues: Sendable {
    private let queues = OSAllocatedUnfairLock<[pid_t: DispatchQueue]>(initialState: [:])

    public init() {}

    public func queue(for pid: pid_t) -> DispatchQueue {
        queues.withLock { queues in
            if let queue = queues[pid] { return queue }
            let queue = DispatchQueue(label: "exowm.app.\(pid)", qos: .userInitiated)
            queues[pid] = queue
            return queue
        }
    }

    public func remove(_ pid: pid_t) {
        _ = queues.withLock { $0.removeValue(forKey: pid) }
    }
}
