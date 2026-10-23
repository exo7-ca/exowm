// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import Foundation

/// config.toml: written with the starter content on first run, then reloaded whenever it's saved.
/// A file that can't be used leaves the last good config in place (DESIGN.md §6.8).
@MainActor
public final class ConfigStore {
    public private(set) var config = Config()
    /// Settings that were skipped, with why.
    public private(set) var warnings: [String] = []
    /// Why the file couldn't be used, if it couldn't.
    public private(set) var error: String?
    /// The file as written, for the settings window; `nil` if it can't be read.
    public private(set) var document: ConfigDocument?
    /// Whether rewriting the file from `document` keeps everything in it, like comments of your own.
    public private(set) var isStandardLayout = true
    public let file: URL
    /// Called when the config in effect changes.
    public var onChange: ((Config) -> Void)?
    /// Called after every load, successful or not.
    public var onLoad: (() -> Void)?

    private var watcher: FileWatcher?

    public init(file: URL = StoragePaths.configFile) {
        self.file = file
    }

    public func start() {
        writeStarterFileIfMissing()
        reload()
        watcher = FileWatcher(file: file) { [weak self] in self?.reload() }
        watcher?.start()
    }

    /// A missing file means the defaults.
    public func reload() {
        var text = ""
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                text = try String(contentsOf: file, encoding: .utf8)
            } catch {
                fail("couldn't read \(file.lastPathComponent): \(error.localizedDescription)")
                return
            }
        }
        document = try? ConfigDocument.parse(text)
        isStandardLayout = document?.isWritten(as: text) ?? false
        do {
            let (config, warnings) = try Config.parse(text)
            let changed = config != self.config
            self.config = config
            self.warnings = warnings
            error = nil
            Log.app.notice("config loaded; warnings: \(warnings.count)")
            for warning in warnings {
                Log.app.notice("config warning: \(warning, privacy: .public)")
            }
            onLoad?()
            if changed { onChange?(config) }
        } catch {
            fail(error.description)
        }
    }

    /// Rewrites the file from `document` (DESIGN.md §6.9), and applies it straight away.
    public func write(_ document: ConfigDocument) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try document.toml.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            Log.app.error("couldn't write the config: \(error.localizedDescription, privacy: .public)")
            return
        }
        reload()
    }

    private func fail(_ message: String) {
        error = message
        Log.app.error("config not applied: \(message, privacy: .public)")
        onLoad?()
    }

    private func writeStarterFileIfMissing() {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Config.starterFile.write(to: file, atomically: true, encoding: .utf8)
            Log.app.notice("wrote a starter config to \(self.file.path(percentEncoded: false), privacy: .public)")
        } catch {
            Log.app.error("couldn't write a starter config: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// state.json: the layout, kept across exowm restarts (DESIGN.md §6.8).
@MainActor
public final class StateStore {
    public let file: URL
    private var pending: DispatchWorkItem?

    public init(file: URL = StoragePaths.stateFile) {
        self.file = file
    }

    public func load() -> SavedState? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let state = SavedState.decode(data) else {
            Log.layout.notice("ignoring an unreadable \(self.file.lastPathComponent, privacy: .public)")
            return nil
        }
        return state
    }

    /// Writes once things have been quiet for a second, so a burst of commands costs one write.
    public func save(_ state: SavedState) {
        pending?.cancel()
        let write = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.write(state) }
        }
        pending = write
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: write)
    }

    public func saveNow(_ state: SavedState) {
        pending?.cancel()
        pending = nil
        write(state)
    }

    private func write(_ state: SavedState) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
        } catch {
            Log.layout.error("couldn't save the layout: \(error.localizedDescription, privacy: .public)")
        }
    }
}
