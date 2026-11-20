// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import SwiftUI

struct KeysTab: View {
    let model: SettingsModel
    @State private var query = ""

    var body: some View {
        let clashes = CommandCatalog.clashes(overrides: model.document.keys, modifier: model.keyModifier)
        SettingsForm(model: model) {
            Section {
                SettingRow("Modifier for the default keys", model, \.keyModifier) {
                    Picker("Modifier for the default keys", selection: model.value(\.keyModifier, default: KeyModifier.option.rawValue)) {
                        Text("⌥").tag(KeyModifier.option.rawValue)
                        Text("⌃⌥").tag(KeyModifier.controlOption.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                TextField("Search", text: $query, prompt: Text("Search"))
                    .labelsHidden()
            }
            ForEach(groups, id: \.name) { group in
                Section(group.name) {
                    ForEach(group.entries, id: \.name) { entry in
                        KeyRow(model: model, entry: entry, clashes: clashes[entry.name] ?? [])
                    }
                }
            }
        }
        .onDisappear { model.stopRecording() }
    }

    /// The commands whose title or key has the search in it.
    private var groups: [(name: String, entries: [CommandCatalog.Entry])] {
        let search = query.trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else { return CommandCatalog.groups }
        let keys = CommandCatalog.keys(overrides: model.document.keys, modifier: model.keyModifier)
        return CommandCatalog.groups.compactMap { group in
            let entries = group.entries.filter { entry in
                let key = keys[entry.name] ?? nil
                return entry.title.localizedCaseInsensitiveContains(search) || group.name.localizedCaseInsensitiveContains(search)
                    || key.map { $0.description.localizedCaseInsensitiveContains(search) || $0.text.localizedCaseInsensitiveContains(search) } == true
            }
            return entries.isEmpty ? nil : (group.name, entries)
        }
    }
}

/// A command and its shortcut: click it, then press the new keys.
private struct KeyRow: View {
    let model: SettingsModel
    let entry: CommandCatalog.Entry
    let clashes: [String]

    private var written: String? { model.document.keys[entry.name] }
    private var isRecording: Bool { model.recording == entry.name }

    var body: some View {
        SettingRow(title: entry.title, isSet: written != nil, reset: { model.setKey(nil, for: entry.name) }) {
            if !clashes.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Also used by: " + clashes.compactMap { CommandCatalog.entry(named: $0)?.title }.joined(separator: ", "))
            }
            if isRecording {
                Button {
                    model.setKey("none", for: entry.name)
                    model.stopRecording()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .help("No shortcut")
            }
            Button {
                if isRecording { model.stopRecording() } else { model.startRecording(entry.name) }
            } label: {
                label.frame(minWidth: 96)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : nil)
        }
    }

    @ViewBuilder private var label: some View {
        if isRecording {
            Text("Type a shortcut").foregroundStyle(Color.accentColor)
        } else if let written, written.lowercased() != "none", KeyBinding.parse(written) == nil {
            Text(written).foregroundStyle(.red).help("exowm can't read this shortcut")
        } else if let key = (written ?? entry.defaultKey(model.keyModifier)).flatMap(KeyBinding.parse) {
            Text(key.description).monospaced()
        } else {
            Text("None").foregroundStyle(.secondary)
        }
    }
}
