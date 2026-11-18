// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import SwiftUI

struct WorkspacesTab: View {
    let model: SettingsModel

    private var count: Int {
        min(max(model.document.workspaceCount ?? Workspaces.count, 1), Workspaces.count)
    }

    var body: some View {
        SettingsForm(model: model) {
            Section {
                SettingRow("Workspaces", model, \.workspaceCount) {
                    Stepper(value: model.value(\.workspaceCount, default: Workspaces.count), in: 1 ... Workspaces.count) {
                        Text("\(count)").monospacedDigit()
                    }
                }
            }
            Section {
                SettingRow("Follow windows sent to another workspace", model, \.followSentWindows) {
                    Toggle("Follow windows sent to another workspace", isOn: model.value(\.followSentWindows, default: true))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
            Section("Labels") {
                ForEach(1 ... count, id: \.self) { number in
                    LabeledContent("\(number)") {
                        TextField("\(number)", text: label(number))
                            .labelsHidden()
                            .frame(width: 160)
                    }
                }
            }
            if model.displayNames.count > 1 {
                Section("Displays") {
                    let ranges = Workspaces.ranges(displays: model.displayNames.count, limit: count)
                    ForEach(Array(zip(model.displayNames, ranges).enumerated()), id: \.offset) { _, display in
                        LabeledContent(display.0, value: Self.describe(display.1, limit: count))
                    }
                }
            }
        }
    }

    /// The workspaces of a range the keys offer: "5–9", "4", or "none".
    private static func describe(_ range: Range<Int>, limit: Int) -> String {
        let offered = range.clamped(to: 0 ..< limit)
        guard let first = offered.first, let last = offered.last else { return "none" }
        return first == last ? "\(first + 1)" : "\(first + 1)–\(last + 1)"
    }

    /// An empty label removes it.
    private func label(_ number: Int) -> Binding<String> {
        Binding(
            get: { model.document.workspaceLabels[String(number)] ?? "" },
            set: { text in model.update { $0.workspaceLabels[String(number)] = text.isEmpty ? nil : text } }
        )
    }
}
