// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import ExoMac

/// Updates (DESIGN.md §6.12): a look at the latest GitHub release once a day, and whenever asked
/// (Check for Updates…). A newer one is offered in the update window: install it, skip it, or
/// leave it for later. Release builds look by themselves unless `[updates] check` is off; exowm Dev
/// looks only when asked.
@MainActor
final class Updater {
    private static let lastCheckKey = "lastUpdateCheck"
    private static let skippedKey = "skippedVersion"

    private let defaults = UserDefaults.standard
    private lazy var window = UpdateWindow(
        onInstall: { [weak self] in self?.install($0) },
        onSkip: { [weak self] in self?.skip($0) }
    )
    private var schedule: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    private var asked = false
    private var isStarted = false

    /// `[updates] check`: whether to look once a day by itself.
    var checksDaily = true {
        didSet { if checksDaily != oldValue { reschedule() } }
    }

    /// Starts the daily checks, if they're on.
    func start() {
        isStarted = true
        reschedule()
    }

    /// The first check a minute from now, then a look every hour at whether a day has gone by, which
    /// also catches up after sleep.
    private func reschedule() {
        schedule?.cancel()
        schedule = nil
        guard isStarted, checksDaily, !StoragePaths.isDevBuild else { return }
        schedule = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            while !Task.isCancelled {
                self?.checkIfDue()
                try? await Task.sleep(for: .seconds(60 * 60))
            }
        }
    }

    /// Check for Updates…: the answer is always shown, even "up to date", and a skipped version is offered again.
    func checkNow() {
        window.show(.checking)
        check(asked: true)
    }

    private func checkIfDue() {
        guard UpdatePolicy.isDue(lastCheck: defaults.object(forKey: Self.lastCheckKey) as? Date, now: .now) else { return }
        check(asked: false)
    }

    private func check(asked: Bool) {
        self.asked = self.asked || asked
        guard checking == nil else { return }
        checking = Task { [weak self] in
            let result: Result<Release?, any Error>
            do {
                result = .success(try await UpdateInstaller.latestRelease(currentVersion: AppInfo.version))
            } catch {
                result = .failure(error)
            }
            self?.finishCheck(result)
        }
    }

    private func finishCheck(_ result: Result<Release?, any Error>) {
        let asked = asked
        self.asked = false
        checking = nil
        // A daily check leaves alone a window that's already up, an install under way above all.
        let quiet = !asked && window.isVisible
        switch result {
        case let .success(release):
            defaults.set(Date.now, forKey: Self.lastCheckKey)
            let skipped = defaults.string(forKey: Self.skippedKey).flatMap(Version.init)
            if let release, UpdatePolicy.offers(release, current: Version(AppInfo.version), skipped: skipped, asked: asked) {
                Log.app.notice("exowm \(release.version.description, privacy: .public) is available")
                if !quiet { window.show(.available(release, cannotInstall: UpdateInstaller.cannotInstallReason)) }
            } else if asked {
                window.show(.upToDate(AppInfo.version))
            }
        case let .failure(error):
            Log.app.error("couldn't check for updates: \(String(describing: error), privacy: .public)")
            if asked { window.show(.failed("exowm couldn't check for updates: \(Self.describe(error))", page: nil)) }
        }
    }

    private func install(_ release: Release) {
        window.show(.installing(release))
        Task { [weak self] in
            do {
                try await UpdateInstaller.install(release)
                UpdateInstaller.relaunch { problem in
                    self?.window.show(.failed(
                        "exowm \(release.version) is installed, but couldn't be started (\(problem)). Quit exowm and open it again.",
                        page: nil
                    ))
                }
            } catch {
                Log.app.error("couldn't install exowm \(release.version.description, privacy: .public): \(String(describing: error), privacy: .public)")
                self?.window.show(.failed("exowm couldn't install the update: \(Self.describe(error)).", page: release.page))
            }
        }
    }

    private func skip(_ release: Release) {
        defaults.set(release.version.description, forKey: Self.skippedKey)
        Log.app.notice("skipping exowm \(release.version.description, privacy: .public)")
    }

    private static func describe(_ error: any Error) -> String {
        (error as? UpdateInstaller.Failure)?.description ?? error.localizedDescription
    }
}
