// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ApplicationServices
import Foundation

public enum AccessibilityPermission {
    /// Whether macOS lets exowm use the Accessibility API. With `prompt`, macOS shows its
    /// "open System Settings" dialog when the permission is missing.
    public static func isGranted(prompt: Bool = false) -> Bool {
        // The value of kAXTrustedCheckOptionPrompt, spelled out: the imported global isn't concurrency-safe.
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// System Settings → Privacy & Security → Accessibility.
    public static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!
}
