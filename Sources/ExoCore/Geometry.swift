// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics

extension CGPoint {
    /// Within `tolerance` points on both axes: apps round their frames, so exact equality is too strict.
    public func isClose(to other: CGPoint, tolerance: Double = 2) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
    }
}

extension CGRect {
    public func isClose(to other: CGRect, tolerance: Double = 2) -> Bool {
        origin.isClose(to: other.origin, tolerance: tolerance)
            && abs(width - other.width) <= tolerance
            && abs(height - other.height) <= tolerance
    }
}
