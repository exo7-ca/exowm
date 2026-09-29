// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// The `[border]` options of config.toml (DESIGN.md §6.7).
public struct BorderSettings: Equatable, Sendable {
    public var enabled: Bool
    /// Points, drawn outside the focused window, in the gap around it.
    public var width: Double
    public var color: RGBAColor

    /// OmniWM's look: 5 pt of #0091FF.
    public init(enabled: Bool = true, width: Double = 5, color: RGBAColor = RGBAColor(red: 0, green: 0x91 / 255, blue: 1)) {
        self.enabled = enabled
        self.width = width
        self.color = color
    }
}

/// A colour with components from 0 to 1, written "#RRGGBB" or "#RRGGBBAA" in the config file.
public struct RGBAColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init?(hex: String) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16) else { return nil }
        let rgba = digits.count == 8 ? value : value << 8 | 0xFF
        func channel(_ shift: UInt32) -> Double {
            Double(rgba >> shift & 0xFF) / 255
        }
        self.init(red: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
    }
}
