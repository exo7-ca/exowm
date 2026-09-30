// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ServiceManagement

/// Starting exowm at login, as one of macOS's login items (System Settings → General → Login Items).
@MainActor
public enum LoginItem {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Why macOS refused, if it did.
    public static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
