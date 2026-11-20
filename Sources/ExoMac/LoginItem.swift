// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation
import ServiceManagement

/// Starting exowm at login (System Settings → General → Login Items), through the launch agent in
/// its bundle (DESIGN.md §6.11): launchd also starts exowm again if it exits abnormally, so a crash
/// doesn't leave the windows it parked off screen there.
@MainActor
public enum LoginItem {
    /// Contents/Library/LaunchAgents/<bundle ID>.plist, put there by Scripts/dev.sh and release.sh.
    private static var agent: SMAppService {
        SMAppService.agent(plistName: "\(Bundle.main.bundleIdentifier ?? "com.jfboily.exowm.dev").plist")
    }

    public static var isEnabled: Bool {
        agent.status == .enabled
    }

    /// Why macOS refused, if it did.
    public static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try agent.register()
            } else {
                try agent.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The launch agent's label, which launchd also gives the copy it starts.
    private static var label: String {
        Bundle.main.bundleIdentifier ?? "com.jfboily.exowm.dev"
    }

    /// With Open at Login on, a copy opened some other way (Finder, `make run`) asks launchd to start
    /// exowm instead, and should then quit: launchd's copy is the one it starts again after a crash.
    /// False if this is launchd's copy, Open at Login is off, or launchd wouldn't.
    public static func handOverToLaunchd() -> Bool {
        guard isEnabled, ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != label else { return false }
        let launchctl = Process()
        launchctl.executableURL = URL(filePath: "/bin/launchctl")
        launchctl.arguments = ["kickstart", "gui/\(getuid())/\(label)"]
        do {
            try launchctl.run()
            launchctl.waitUntilExit()
        } catch {
            return false
        }
        guard launchctl.terminationStatus == 0 else { return false }
        Log.app.notice("handing over to launchd's copy, which it restarts after a crash")
        return true
    }

    /// Before 1.8, Open at Login made the app itself a login item, which nothing restarts after a
    /// crash: that becomes the launch agent.
    public static func migrate() {
        guard SMAppService.mainApp.status == .enabled else { return }
        try? SMAppService.mainApp.unregister()
        if let problem = setEnabled(true) {
            Log.app.error("couldn't move Open at Login to the launch agent: \(problem, privacy: .public)")
        } else {
            Log.app.notice("Open at Login now uses the launch agent, which restarts exowm after a crash")
        }
    }
}
