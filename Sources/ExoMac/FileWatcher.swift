// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import Foundation

/// Calls `onChange` shortly after a file changes, however it's saved: in place, or by writing a new file
/// and renaming it over the old one, as most editors do (DESIGN.md §6.8). Watches the folder for the
/// latter, and the file itself for the former.
@MainActor
public final class FileWatcher {
    private let file: URL
    private let onChange: @MainActor () -> Void
    private var folderSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    /// Editors often write in several steps; wait for them to finish.
    private static let settleDelay = 0.2

    public init(file: URL, onChange: @escaping @MainActor () -> Void) {
        self.file = file
        self.onChange = onChange
    }

    public func start() {
        folderSource = watch(file.deletingLastPathComponent().path, for: .write)
        watchFile()
    }

    /// Whatever is at the file's path now: after a rename-over, that's a different file.
    private func watchFile() {
        fileSource?.cancel()
        fileSource = watch(file.path, for: [.write, .extend, .delete, .rename])
    }

    private func watch(_ path: String, for events: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.changed() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func changed() {
        watchFile()
        pending?.cancel()
        let notify = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.onChange() }
        }
        pending = notify
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: notify)
    }
}
