// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import ExoMac
import Observation
import SwiftUI

/// What the settings window edits: config.toml as written (DESIGN.md §6.9). Every change is saved a
/// moment later, and exowm applies it at once; changes made to the file elsewhere show up here.
@MainActor
@Observable
final class SettingsModel {
    private(set) var document: ConfigDocument
    /// Why the window can't edit the file, if it can't: it doesn't parse.
    private(set) var problem: String?
    /// The file has things rewriting it would lose, like comments of your own, until you say it may.
    private(set) var needsConsent = false
    /// The displays left to right, for showing which workspaces each holds.
    private(set) var displayNames: [String] = []

    @ObservationIgnored private let store: ConfigStore
    /// The last document written, to tell the file changing under us from our own writes.
    @ObservationIgnored private var written: ConfigDocument?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var consented = false

    init(store: ConfigStore) {
        self.store = store
        document = store.document ?? ConfigDocument()
        reloaded()
    }

    var canEdit: Bool {
        problem == nil && !needsConsent
    }

    /// After the store loads the file, ours or someone else's edit.
    func reloaded() {
        displayNames = ScreenGeometry.screens().map(\.name)
        guard let current = store.document else {
            problem = store.error ?? "config.toml can't be read"
            return
        }
        problem = nil
        needsConsent = !store.isStandardLayout && !consented
        if current != written, current != document, pendingSave == nil {
            document = current
        }
    }

    func allowRewriting() {
        consented = true
        needsConsent = false
    }

    func openFile() {
        NSWorkspace.shared.open(store.file)
    }

    func update(_ change: (inout ConfigDocument) -> Void) {
        var changed = document
        change(&changed)
        guard changed != document, canEdit else { return }
        document = changed
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.pendingSave = nil
            self.written = self.document
            self.store.write(self.document)
        }
    }

    /// A setting as a control sees it: the default while it isn't set.
    func value<Value>(_ setting: WritableKeyPath<ConfigDocument, Value?>, default defaultValue: Value) -> Binding<Value> {
        Binding(
            get: { self.document[keyPath: setting] ?? defaultValue },
            set: { value in self.update { $0[keyPath: setting] = value } }
        )
    }

    func isSet<Value>(_ setting: WritableKeyPath<ConfigDocument, Value?>) -> Bool {
        document[keyPath: setting] != nil
    }

    /// Back to the default: commented out in the file.
    func reset<Value>(_ setting: WritableKeyPath<ConfigDocument, Value?>) {
        update { $0[keyPath: setting] = nil }
    }
}
