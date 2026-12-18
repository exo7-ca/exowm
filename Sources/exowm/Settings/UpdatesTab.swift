// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import SwiftUI

struct UpdatesTab: View {
    let model: SettingsModel

    var body: some View {
        SettingsForm(model: model) {
            Section {
                SettingRow("Check for updates once a day", model, \.checkForUpdates) {
                    Toggle("Check for updates once a day", isOn: model.value(\.checkForUpdates, default: true))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            } footer: {
                Text("exowm asks GitHub for its latest release, and offers a newer one. Check for Updates… in the menu works either way.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
