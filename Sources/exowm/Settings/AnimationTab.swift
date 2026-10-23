// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ExoCore
import SwiftUI

struct AnimationTab: View {
    let model: SettingsModel
    private let defaults = AnimationSettings()

    var body: some View {
        SettingsForm(model: model) {
            Section {
                SettingRow("Animations", model, \.animationEnabled) {
                    Toggle("Animations", isOn: model.value(\.animationEnabled, default: defaults.enabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingRow("Speed", model, \.stiffness) {
                    ValueSlider(value: model.value(\.stiffness, default: defaults.stiffness), range: 100 ... 2000, step: 50) {
                        String(Int($0))
                    }
                }
                SettingRow("Damping", model, \.dampingRatio) {
                    ValueSlider(value: model.value(\.dampingRatio, default: defaults.dampingRatio), range: 0.3 ... 1.5, step: 0.05) {
                        String(format: "%.2f", $0)
                    }
                }
            }
            Section {
                SpringPreview(
                    stiffness: model.document.stiffness ?? defaults.stiffness,
                    dampingRatio: model.document.dampingRatio ?? defaults.dampingRatio
                )
            }
        }
    }
}

/// A strip of columns that scrolls back and forth on the spring windows use (DESIGN.md §6.6).
private struct SpringPreview: View {
    let stiffness: Double
    let dampingRatio: Double
    @State private var focused = 1

    private let widths: [CGFloat] = [70, 110, 90, 110, 70]
    private let gap: CGFloat = 6

    var body: some View {
        HStack(spacing: 16) {
            GeometryReader { geometry in
                HStack(spacing: gap) {
                    ForEach(widths.indices, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 5)
                            .fill(index == focused ? Color.accentColor : Color.secondary.opacity(0.35))
                            .frame(width: widths[index])
                    }
                }
                .offset(x: geometry.size.width / 2 - centre(of: focused))
            }
            .frame(height: 54)
            .clipShape(.rect(cornerRadius: 6))
            Button("Preview") {
                withAnimation(.interpolatingSpring(mass: 1, stiffness: stiffness, damping: 2 * dampingRatio * stiffness.squareRoot())) {
                    focused = focused == 1 ? 3 : 1
                }
            }
        }
    }

    private func centre(of index: Int) -> CGFloat {
        widths.prefix(index).reduce(0) { $0 + $1 + gap } + widths[index] / 2
    }
}
