// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// Stand-in for OmniWM's diagnostics recorder, so PrivateAPIs.swift (imported unchanged from OmniWM)
/// compiles. OmniWM counts these fallbacks; exowm logs them.
final class FallbackFiringRecorder: Sendable {
    enum Channel: String, Sendable {
        case ax
        case skylight
    }

    static let shared = FallbackFiringRecorder()

    func note(_ channel: Channel, _ key: String) {
        Log.focus.error("\(channel.rawValue, privacy: .public) call failed: \(key, privacy: .public)")
    }
}
