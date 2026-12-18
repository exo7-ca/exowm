// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoMac

@main
@MainActor
enum ExoApp {
    /// NSApplication only keeps a weak reference to its delegate.
    private static let delegate = AppDelegate()

    static func main() {
        // A copy started by an update waits for the one it replaces to quit (DESIGN.md §6.12).
        UpdateInstaller.waitForReplacedCopy()
        // One exowm at a time: two would fight over the windows. A copy that's on its way out (one
        // handing over to launchd, or just quit) gets two seconds to go; if another stays, this one
        // leaves quietly, which launchd doesn't take as a reason to start it again (DESIGN.md §6.11).
        if anotherCopyStays() { exit(0) }
        // With Open at Login on, the copy that runs is launchd's, which it starts again after a crash:
        // one opened any other way hands over to it.
        if LoginItem.handOverToLaunchd() { exit(0) }
        let app = NSApplication.shared
        app.delegate = delegate
        // Info.plist sets LSUIElement for the bundle; this covers unbundled runs.
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// Whether another copy of this app is running, after giving it two seconds to quit.
private func anotherCopyStays() -> Bool {
    guard let id = Bundle.main.bundleIdentifier else { return false }
    let me = ProcessInfo.processInfo.processIdentifier
    for _ in 0 ..< 20 {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != me && !$0.isTerminated }
        if others.isEmpty { return false }
        Thread.sleep(forTimeInterval: 0.1)
    }
    return true
}

enum AppInfo {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "exowm"
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
