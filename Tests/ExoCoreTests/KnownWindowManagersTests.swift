// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Testing

@Suite("Known window managers")
struct KnownWindowManagersTests {
    @Test func findsAppsByBundleID() {
        let running = KnownWindowManagers.running(
            bundleIDs: ["com.apple.Safari", "com.barut.OmniWM", "com.knollsoft.Hookshot"],
            processNames: []
        )
        #expect(running == ["OmniWM", "Rectangle Pro"])
    }

    @Test func findsDaemonsByProcessName() {
        #expect(KnownWindowManagers.running(bundleIDs: [], processNames: ["launchd", "yabai"]) == ["yabai"])
    }

    @Test func reportsNothingWhenNoneAreRunning() {
        #expect(KnownWindowManagers.running(bundleIDs: ["com.apple.Safari"], processNames: ["launchd"]).isEmpty)
    }
}
