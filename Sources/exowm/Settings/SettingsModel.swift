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
    /// The command whose shortcut is being recorded.
    private(set) var recording: String?
    /// The apps with windows open, for making a rule from one.
    private(set) var openApps: [OpenApp] = []

    /// Told when recording starts and stops: exowm's own keys stand aside meanwhile.
    @ObservationIgnored var onRecordingChange: ((Bool) -> Void)?
    /// The windows exowm manages: (bundle ID, app name, title).
    @ObservationIgnored var managedWindows: () -> [(bundleID: String, app: String, title: String)] = { [] }
    @ObservationIgnored private var monitor: Any?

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

    // MARK: Keys

    /// The modifier of the default keys, as the file sets it.
    var keyModifier: KeyModifier {
        document.keyModifier.flatMap(KeyModifier.init(rawValue:)) ?? .option
    }

    /// The next keys pressed with a modifier become the command's shortcut. Escape cancels; delete
    /// alone leaves the command without one.
    func startRecording(_ name: String) {
        stopRecording()
        guard canEdit else { return }
        recording = name
        onRecordingChange?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording != nil else { return }
        recording = nil
        onRecordingChange?(false)
    }

    /// `nil` puts the default back; "none" leaves the command without a key.
    func setKey(_ text: String?, for name: String) {
        let defaultText = CommandCatalog.entry(named: name)?.defaultKey(keyModifier).flatMap(KeyBinding.parse)?.text ?? "none"
        update { $0.keys[name] = text == defaultText ? nil : text }
    }

    private func record(_ event: NSEvent) {
        guard let name = recording else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: KeyBinding.Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        if modifiers.isEmpty, event.keyCode == 0x35 {
            stopRecording()
        } else if modifiers.isEmpty, event.keyCode == 0x33 || event.keyCode == 0x75 {
            setKey("none", for: name)
            stopRecording()
        } else if let key = KeyBinding(keyCode: event.keyCode, modifiers: modifiers) {
            setKey(key.text, for: name)
            stopRecording()
        } else {
            NSSound.beep()
        }
    }

    // MARK: Rules

    struct OpenApp: Identifiable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
        let titles: [String]
    }

    /// The apps of the windows exowm manages, for "Add rule for a window". From what exowm already
    /// knows: asking every app for its windows takes a second or more.
    func refreshOpenApps() {
        var apps: [String: OpenApp] = [:]
        for window in managedWindows() {
            let titles = apps[window.bundleID]?.titles ?? []
            let title = window.title.isEmpty || titles.contains(window.title) ? [] : [window.title]
            apps[window.bundleID] = OpenApp(bundleID: window.bundleID, name: window.app, titles: (titles + title).sorted())
        }
        openApps = apps.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The display that workspace `index` (zero-based) is on, if there are several.
    func displayName(ofWorkspace index: Int) -> String? {
        guard displayNames.count > 1 else { return nil }
        let count = min(max(document.workspaceCount ?? Workspaces.count, 1), Workspaces.count)
        let ranges = Workspaces.ranges(displays: displayNames.count, limit: count)
        return ranges.firstIndex { $0.contains(index) }.map { displayNames[$0] }
    }

    /// Back to the default: commented out in the file.
    func reset<Value>(_ setting: WritableKeyPath<ConfigDocument, Value?>) {
        update { $0[keyPath: setting] = nil }
    }
}
