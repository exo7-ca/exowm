// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import SwiftUI

struct LayoutTab: View {
    let model: SettingsModel
    private let defaults = LayoutSettings()

    var body: some View {
        SettingsForm(model: model) {
            Section("Spacing") {
                SettingRow("Gap", model, \.gap) {
                    ValueSlider(value: model.value(\.gap, default: defaults.gap), range: 0 ... 48, step: 1, text: Format.points)
                }
                SettingRow("Extra margin at screen edges", model, \.outerGap) {
                    ValueSlider(value: model.value(\.outerGap, default: defaults.outerGap), range: 0 ... 48, step: 1, text: Format.points)
                }
            }
            Section("Columns") {
                SettingRow("Width presets", model, \.widthPresets) {
                    PresetEditor(presets: model.value(\.widthPresets, default: defaults.widthPresets))
                }
                SettingRow("New columns", model, \.defaultWidth) {
                    let presets = model.document.widthPresets ?? defaults.widthPresets
                    let current = model.document.defaultWidth ?? defaults.defaultWidth
                    Picker("New columns", selection: model.value(\.defaultWidth, default: defaults.defaultWidth)) {
                        ForEach(Self.choices(presets, current), id: \.self) { width in
                            Text(Format.percent(width)).tag(width)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SettingRow("Comfortable width", model, \.comfortableWidth) {
                    ValueSlider(
                        value: model.value(\.comfortableWidth, default: defaults.comfortableWidth), range: 600 ... 2400, step: 50,
                        text: Format.points
                    )
                }
                SettingRow("Windows per column", model, \.maxWindowsPerColumn) {
                    let current = model.document.maxWindowsPerColumn ?? defaults.maxWindowsPerColumn
                    Picker("Windows per column", selection: model.value(\.maxWindowsPerColumn, default: defaults.maxWindowsPerColumn)) {
                        ForEach(Array(Set([1, 2, 3, current])).sorted(), id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SettingRow("A lone window fills the screen", model, \.singleWindow) {
                    Toggle("A lone window fills the screen", isOn: Binding(
                        get: { (model.document.singleWindow ?? "fill") != "keep" },
                        set: { fill in model.update { $0.singleWindow = fill ? "fill" : "keep" } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
            Section("Scrolling") {
                SettingRow("Bring the focused column into view", model, \.reveal) {
                    Picker("Bring the focused column into view", selection: model.value(\.reveal, default: defaults.reveal.rawValue)) {
                        Text("Minimal").tag(RevealMode.minimal.rawValue)
                        Text("Centred").tag(RevealMode.center.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SettingRow("Circular strip", model, \.circular) {
                    Toggle("Circular strip", isOn: model.value(\.circular, default: defaults.circular))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingRow("Focus wraps around the strip", model, \.wrapFocus) {
                    Toggle("Focus wraps around the strip", isOn: model.value(\.wrapFocus, default: defaults.wrapFocus))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingRow("Presentation width", model, \.presentationWidth) {
                    ValueSlider(
                        value: model.value(\.presentationWidth, default: defaults.presentationWidth), range: 0.3 ... 1, step: 0.01,
                        text: Format.percent
                    )
                }
            }
        }
    }

    /// The presets, and the current width too if it isn't one of them.
    private static func choices(_ presets: [Double], _ current: Double) -> [Double] {
        presets.contains(current) ? presets : (presets + [current]).sorted()
    }
}

/// The width presets as percentages: remove one with its ×, add one with +.
private struct PresetEditor: View {
    @Binding var presets: [Double]
    @State private var adding = false
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(presets.enumerated()), id: \.offset) { index, width in
                HStack(spacing: 3) {
                    Text(Format.percent(width)).monospacedDigit()
                    if presets.count > 1 {
                        Button {
                            presets.remove(at: index)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .buttonStyle(.borderless)
                        .help("Remove \(Format.percent(width))")
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.quaternary, in: .capsule)
            }
            Button {
                text = ""
                adding = true
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("Add a preset")
            .popover(isPresented: $adding, arrowEdge: .bottom) {
                HStack {
                    TextField("40", text: $text)
                        .frame(width: 60)
                        .onSubmit(add)
                    Text("%")
                    Button("Add", action: add)
                        .disabled(width == nil)
                }
                .padding(12)
            }
        }
    }

    /// 5 % to 100 %, kept to four places like the file.
    private var width: Double? {
        guard let percent = Double(text.replacingOccurrences(of: ",", with: ".")), (5 ... 100).contains(percent) else { return nil }
        return (percent * 100).rounded() / 10000
    }

    private func add() {
        guard let width else { return }
        if !presets.contains(width) { presets = (presets + [width]).sorted() }
        adding = false
    }
}
