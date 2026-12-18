// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import ExoMac

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusMenu = StatusMenu()
    private let windowManager = WindowManager()
    private let configStore = ConfigStore()
    private let updater = Updater()
    private lazy var settingsWindow = SettingsWindow(store: configStore)
    private var terminationSignal: DispatchSourceSignal?
    private var listSignal: DispatchSourceSignal?
    private var pauseSignal: DispatchSourceSignal?
    private var isTerminating = false
    private var hasRepliedToTermination = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("\(AppInfo.name, privacy: .public) \(AppInfo.version, privacy: .public) starting")
        installTerminationHandler()
        LoginItem.migrate()
        installListHandler()
        installPauseHandler()
        statusMenu.onListWindows = { [weak self] in self?.listWindows() }
        statusMenu.onTogglePause = { [weak self] in self?.togglePause() }
        statusMenu.onMenuWillOpen = { [weak self] in self?.refreshStatus() }
        statusMenu.onOpenSettings = { [weak self] in self?.settingsWindow.show() }
        statusMenu.onCheckForUpdates = { [weak self] in self?.updater.checkNow() }
        settingsWindow.model.onRecordingChange = { [weak self] recording in self?.windowManager.isRecordingKeys = recording }
        settingsWindow.model.managedWindows = { [weak self] in self?.windowManager.managedWindows ?? [] }
        statusMenu.onOpenConfig = { [weak self] in self?.openConfig() }
        statusMenu.onReloadConfig = { [weak self] in self?.configStore.reload() }
        windowManager.onStatusChange = { [weak self] status in self?.show(status) }
        windowManager.onWorkspacesChange = { [weak self] summary in self?.show(summary) }
        statusMenu.onSelectWorkspace = { [weak self] index in self?.windowManager.showWorkspace(index) }
        configStore.onChange = { [weak self] config in
            self?.windowManager.apply(config)
            self?.updater.checksDaily = config.checkForUpdates
        }
        configStore.onLoad = { [weak self] in
            self?.showConfigStatus()
            self?.settingsWindow.model.reloaded()
        }
        configStore.start()
        windowManager.apply(configStore.config)
        updater.checksDaily = configStore.config.checkForUpdates
        refreshStatus()
        updater.start()

        if AccessibilityPermission.isGranted(prompt: true) {
            windowManager.start()
        } else {
            Log.app.notice("waiting for Accessibility permission")
            waitForPermission()
        }
    }

    /// Parked windows go back on screen before exowm quits, so none get stranded.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        windowManager.prepareToQuit { [weak self] in self?.replyToTermination() }
        // Don't let a frozen app hold up quitting.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.replyToTermination()
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.app.notice("quitting")
    }

    private func replyToTermination() {
        guard !hasRepliedToTermination else { return }
        hasRepliedToTermination = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    private func refreshStatus() {
        statusMenu.showPermission(granted: AccessibilityPermission.isGranted())
        statusMenu.showOtherWindowManagers(ConflictDetector.runningWindowManagers().map(\.name))
        show(windowManager.status)
        show(windowManager.summary)
    }

    private func show(_ summary: WindowManager.WorkspaceSummary) {
        statusMenu.showWorkspaces(
            active: summary.active, count: summary.count, labels: summary.labels, windowCounts: summary.windowCounts,
            shown: summary.shown, displays: summary.displays, focusedDisplay: summary.focusedDisplay
        )
    }

    private func show(_ status: WindowManager.Status) {
        let pausedByUser = windowManager.isPausedByUser
        switch status {
        case .starting:
            statusMenu.showManager("Starting…", paused: false, pausedByUser: pausedByUser)
        case let .managing(count):
            statusMenu.showManager("Managing \(count) window\(count == 1 ? "" : "s")", paused: false, pausedByUser: pausedByUser)
        case let .paused(reason):
            statusMenu.showManager(reason.map { "Paused: \($0)" } ?? "Paused", paused: true, pausedByUser: pausedByUser)
        }
    }

    private func showConfigStatus() {
        if let error = configStore.error {
            statusMenu.showConfig("Config error: using the last good settings", details: [error])
        } else if configStore.warnings.isEmpty {
            statusMenu.showConfig("Config: OK", details: [])
        } else {
            let count = configStore.warnings.count
            statusMenu.showConfig("Config: \(count) warning\(count == 1 ? "" : "s")", details: configStore.warnings)
        }
    }

    private func openConfig() {
        NSWorkspace.shared.open(configStore.file)
    }

    private func togglePause() {
        windowManager.setPaused(!windowManager.isPausedByUser)
        show(windowManager.status)
    }

    private func waitForPermission() {
        Task { [weak self] in
            while !AccessibilityPermission.isGranted() {
                try? await Task.sleep(for: .seconds(1))
            }
            Log.app.notice("Accessibility permission granted")
            self?.refreshStatus()
            self?.windowManager.start()
        }
    }

    /// The M0 report: every window and what exowm would do with it, in the log and windows.txt.
    private func listWindows() {
        let started = Date.now
        let windows = WindowEnumerator.snapshot()
        let elapsed = Int((Date.now.timeIntervalSince(started) * 1000).rounded())

        let rules = configStore.config.rules
        let report = WindowReport.render(windows, rules: rules, at: .now, elapsedMilliseconds: elapsed)
        for line in report.split(separator: "\n") {
            Log.windows.info("\(String(line), privacy: .public)")
        }
        let counts = WindowReport.counts(windows, rules: rules)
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

    /// SIGUSR1 writes the window list, like List Windows in the menu: `pkill -USR1 -f exowm`.
    private func installListHandler() {
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.listWindows() }
        }
        source.resume()
        listSignal = source
    }

    /// SIGUSR2 toggles Pause, like the menu item: `pkill -USR2 -f exowm`.
    private func installPauseHandler() {
        signal(SIGUSR2, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.togglePause() }
        }
        source.resume()
        pauseSignal = source
    }

    /// `kill` and `pkill` send SIGTERM. Treat it like Quit, so parked windows get moved back on screen.
    private func installTerminationHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            // Not directly: quitting waits for the unparking to report back on the main queue,
            // which can't happen while this main-queue handler is still running.
            RunLoop.main.perform {
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
        }
        source.resume()
        terminationSignal = source
    }
}
