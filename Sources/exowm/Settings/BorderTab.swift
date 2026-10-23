// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import SwiftUI

struct BorderTab: View {
    let model: SettingsModel
    private let defaults = BorderSettings()

    var body: some View {
        SettingsForm(model: model) {
            Section {
                SettingRow("Focus border", model, \.borderEnabled) {
                    Toggle("Focus border", isOn: model.value(\.borderEnabled, default: defaults.enabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingRow("Width", model, \.borderWidth) {
                    ValueSlider(value: model.value(\.borderWidth, default: defaults.width), range: 1 ... 20, step: 1, text: Format.points)
                }
                SettingRow("Colour", model, \.borderColor) {
                    ColorPicker("Colour", selection: colour, supportsOpacity: true)
                        .labelsHidden()
                }
            }
        }
    }

    /// The colour as written, "#RRGGBB" or "#RRGGBBAA"; one that doesn't parse shows the default.
    private var colour: Binding<Color> {
        Binding(
            get: {
                let rgba = model.document.borderColor.flatMap(RGBAColor.init(hex:)) ?? defaults.color
                return Color(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
            },
            set: { colour in
                guard let srgb = NSColor(colour).usingColorSpace(.sRGB) else { return }
                let rgba = RGBAColor(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent, alpha: srgb.alphaComponent)
                model.update { $0.borderColor = rgba.hex }
            }
        )
    }
}
