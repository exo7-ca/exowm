// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import ExoMac

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusMenu = StatusMenu()
    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("\(AppInfo.name, privacy: .public) \(AppInfo.version, privacy: .public) starting")
        installTerminationHandler()
        statusMenu.onListWindows = { [weak self] in self?.listWindows() }
        statusMenu.onMenuWillOpen = { [weak self] in self?.refreshStatus() }

        refreshStatus()
        let others = ConflictDetector.runningWindowManagers()
        if !others.isEmpty {
            // M0 only reads windows, so this is a warning. From M1 on, exowm won't manage windows alongside them.
            Log.app.warning("other window managers running: \(others.joined(separator: ", "), privacy: .public)")
        }

        if AccessibilityPermission.isGranted(prompt: true) {
            listWindows()
        } else {
            Log.app.notice("waiting for Accessibility permission")
            waitForPermission()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.app.notice("quitting")
    }

    private func refreshStatus() {
        statusMenu.showPermission(granted: AccessibilityPermission.isGranted())
        statusMenu.showOtherWindowManagers(ConflictDetector.runningWindowManagers())
    }

    private func waitForPermission() {
        Task { [weak self] in
            while !AccessibilityPermission.isGranted() {
                try? await Task.sleep(for: .seconds(1))
            }
            Log.app.notice("Accessibility permission granted")
            self?.refreshStatus()
            self?.listWindows()
        }
    }

    private func listWindows() {
        guard AccessibilityPermission.isGranted() else {
            Log.windows.error("can't list windows without Accessibility permission")
            return
        }
        let started = Date.now
        let windows = WindowEnumerator.snapshot()
        let elapsed = Int((Date.now.timeIntervalSince(started) * 1000).rounded())

        let report = WindowReport.render(windows, at: .now, elapsedMilliseconds: elapsed)
        for line in report.split(separator: "\n") {
            Log.windows.info("\(String(line), privacy: .public)")
        }
        let counts = WindowReport.counts(windows)
        statusMenu.showWindowCounts(counts)
        Log.windows.notice(
            "listed \(counts.total) windows (\(counts.tile) tile, \(counts.float) float, \(counts.ignore) ignore) in \(elapsed) ms"
        )
        save(report)
    }

    private func save(_ report: String) {
        let directory = StoragePaths.stateDirectory
        let file = directory.appending(path: "windows.txt")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try report.write(to: file, atomically: true, encoding: .utf8)
            statusMenu.windowListFile = file
            Log.windows.notice("window list saved to \(file.path(percentEncoded: false), privacy: .public)")
        } catch {
            Log.windows.error("couldn't save the window list: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// `kill` and `pkill` send SIGTERM. Treat it like Quit, so shutdown work (unparking windows, from M1) runs.
    private func installTerminationHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
        source.resume()
        terminationSignal = source
    }
}
