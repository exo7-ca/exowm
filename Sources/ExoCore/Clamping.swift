// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// Stand-in for OmniWM's `clamped(to:)` helper, so SpringAnimation.swift (imported unchanged from
/// OmniWM) compiles.
extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
