// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import SwiftUI

/// A tab's form, under a notice when the file can't be edited yet.
struct SettingsForm<Content: View>: View {
    let model: SettingsModel
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            if let problem = model.problem {
                Section {
                    Label("config.toml has an error, so it can't be changed here: \(problem)", systemImage: "exclamationmark.triangle")
                    Button("Open config.toml") { model.openFile() }
                }
            } else if model.needsConsent {
                Section {
                    Label(
                        "config.toml has comments or a layout of your own. Changing settings here rewrites it in the standard layout, without them.",
                        systemImage: "info.circle"
                    )
                    HStack {
                        Button("Allow rewriting") { model.allowRewriting() }
                        Button("Open config.toml") { model.openFile() }
                    }
                }
            }
            Group { content }.disabled(!model.canEdit)
        }
        .formStyle(.grouped)
    }
}

/// A labelled control with a button that puts the setting back to its default, shown while it's set.
struct SettingRow<Control: View>: View {
    let title: String
    let isSet: Bool
    let reset: () -> Void
    @ViewBuilder let control: Control

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                control
                Button(action: reset) {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help("Back to the default")
                .opacity(isSet ? 1 : 0)
                .disabled(!isSet)
            }
        }
    }
}

extension SettingRow {
    /// A row for one optional setting of the document.
    init<Value>(_ title: String, _ model: SettingsModel, _ setting: WritableKeyPath<ConfigDocument, Value?>, @ViewBuilder control: () -> Control) {
        self.init(title: title, isSet: model.isSet(setting), reset: { model.reset(setting) }, control: control)
    }
}

/// A slider with its value written beside it.
struct ValueSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let text: (Double) -> String

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: { value = $0 }), in: range, step: step)
                .frame(width: 180)
            Text(text(value))
                .monospacedDigit()
                .frame(width: 52, alignment: .trailing)
        }
    }
}

enum Format {
    static func points(_ value: Double) -> String {
        (value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)) + " pt"
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded())) %"
    }
}
