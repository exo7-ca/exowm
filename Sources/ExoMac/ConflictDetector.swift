// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import Darwin
import ExoCore

@MainActor
public enum ConflictDetector {
    /// Other window managers currently running.
    public static func runningWindowManagers() -> [KnownWindowManager] {
        let bundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return KnownWindowManagers.running(bundleIDs: bundleIDs, processNames: runningProcessNames())
    }

    /// Daemons like yabai have no app bundle, so they only show up in the process list.
    private static func runningProcessNames() -> Set<String> {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [] }

        var names = Set<String>()
        var name = [CChar](repeating: 0, count: 64)
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard proc_name(pid, &name, UInt32(name.count)) > 0 else { continue }
            names.insert(name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        return names
    }
}
