// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import Security

/// Finding, downloading and installing a new release from GitHub (DESIGN.md §6.12). A download is
/// installed only if its code signature satisfies this app's designated requirement: the same bundle
/// ID, signed by the same Developer ID team. That's also what macOS checks to keep the Accessibility
/// permission, so an update that installs keeps it.
public enum UpdateInstaller {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/exo7-ca/exowm/releases/latest")!
    /// The argument a relaunched copy gets: wait for this process to quit first.
    public static let relaunchArgument = "--after-update-of"

    public struct Failure: Error, CustomStringConvertible {
        public var description: String

        init(_ description: String) {
            self.description = description
        }
    }

    /// The latest published release, if it has the app's zip.
    public static func latestRelease(currentVersion: String) async throws -> Release? {
        var request = URLRequest(url: latestReleaseURL, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("exowm/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // No release yet.
        if status == 404 { return nil }
        guard status == 200 else { throw Failure("GitHub answered \(status)") }
        return try Release.fromGitHub(data)
    }

    /// Why this copy can't replace itself, if it can't: then the release page is offered instead.
    @MainActor
    public static var cannotInstallReason: String? {
        if StoragePaths.isDevBuild { return "exowm Dev is built from source and doesn't update itself." }
        guard runningTeamIdentifier() != nil else {
            return "This copy of exowm isn't signed with a Developer ID, so an update can't be checked."
        }
        let app = Bundle.main.bundleURL
        if app.path(percentEncoded: false).contains("/AppTranslocation/") {
            return "macOS runs this copy from a read-only place. Move exowm.app to Applications first."
        }
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path(percentEncoded: false)) else {
            return "exowm can't write to the folder it's in: \(app.deletingLastPathComponent().path(percentEncoded: false))."
        }
        return nil
    }

    /// Downloads `release`, checks it, and puts it in place of the running app, which keeps running
    /// from the old files until it quits. Throws, leaving the app as it was, if anything's wrong.
    public static func install(_ release: Release) async throws {
        let app = Bundle.main.bundleURL
        let fileManager = FileManager.default
        // On the app's volume, so the swap is a rename.
        let work = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fileManager.removeItem(at: work) }

        let (downloaded, response) = try await URLSession.shared.download(from: release.download)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure("the download failed (\((response as? HTTPURLResponse)?.statusCode ?? 0))")
        }
        let zip = work.appending(path: "exowm.zip")
        try fileManager.moveItem(at: downloaded, to: zip)
        let unzipped = work.appending(path: "unzipped", directoryHint: .isDirectory)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path(percentEncoded: false), unzipped.path(percentEncoded: false)])
        let new = unzipped.appending(path: app.lastPathComponent, directoryHint: .isDirectory)
        guard fileManager.fileExists(atPath: new.path(percentEncoded: false)) else {
            throw Failure("the download has no \(app.lastPathComponent)")
        }

        try checkSignature(of: new)
        let info = Bundle(url: new)?.infoDictionary
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              (info?["CFBundleShortVersionString"] as? String).flatMap(Version.init) == release.version else {
            throw Failure("the download isn't exowm \(release.version)")
        }

        _ = try fileManager.replaceItemAt(app, withItemAt: new)
        Log.app.notice("installed exowm \(release.version.description, privacy: .public) in \(app.path(percentEncoded: false), privacy: .public)")
    }

    /// Starts the newly installed app, which waits for this one to quit, then quits this one: the
    /// usual way, so parked windows come back on screen first.
    @MainActor
    public static func relaunch(onFailure: @escaping @MainActor (String) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        configuration.arguments = [relaunchArgument, String(ProcessInfo.processInfo.processIdentifier)]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            Task { @MainActor in
                if let error {
                    Log.app.error("couldn't start the new version: \(error.localizedDescription, privacy: .public)")
                    onFailure(error.localizedDescription)
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// In a copy started by `relaunch`: waits, up to 15 seconds, for the copy it replaces to quit.
    public static func waitForReplacedCopy(arguments: [String] = CommandLine.arguments) {
        guard let flag = arguments.firstIndex(of: relaunchArgument), arguments.indices.contains(flag + 1),
              let pid = pid_t(arguments[flag + 1]), pid > 0 else { return }
        for _ in 0 ..< 150 {
            if kill(pid, 0) != 0, errno == ESRCH { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// Throws unless the app at `url` is validly signed, strictly, and satisfies the running app's
    /// designated requirement.
    private static func checkSignature(of url: URL) throws {
        var requirement: SecRequirement?
        guard let me = runningCode(),
              SecCodeCopyDesignatedRequirement(me, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure("exowm couldn't read its own signature")
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw Failure("the download isn't a signed app")
        }
        var error: Unmanaged<CFError>?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidityWithErrors(code, flags, requirement, &error) == errSecSuccess else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "unknown"
            throw Failure("the download isn't signed by exowm's developer (\(reason))")
        }
    }

    /// The Developer ID team that signed the running app; nil for ad-hoc or unsigned builds.
    private static func runningTeamIdentifier() -> String? {
        var info: CFDictionary?
        guard let me = runningCode(),
              SecCodeCopySigningInformation(me, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// The running app's code, on disk.
    private static func runningCode() -> SecStaticCode? {
        var me: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &code) == errSecSuccess else { return nil }
        return code
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure("\(URL(filePath: tool).lastPathComponent) failed (\(process.terminationStatus))")
        }
    }
}
