// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// The layout options from DESIGN.md §6.8. Hard-coded defaults until the config file lands in M3.
public struct LayoutSettings: Equatable, Sendable {
    /// Space between columns, and between the columns and the screen edges.
    public var gap: Double
    /// Extra margin between the screen edges and the strip.
    public var outerGap: Double
    /// Column widths to cycle through, as proportions of the working width.
    public var widthPresets: [Double]
    public var defaultWidth: Double
    /// Focusing past the last column goes to the first one, and back.
    public var wrapFocus: Bool
    /// A workspace holding a single window shows it over the whole working area.
    public var singleWindowFill: Bool
    /// The most windows a column can stack (DESIGN.md D7).
    public var maxWindowsPerColumn: Int

    public init(
        gap: Double = 16,
        outerGap: Double = 0,
        widthPresets: [Double] = [1.0 / 3, 1.0 / 2, 2.0 / 3],
        defaultWidth: Double = 1.0 / 2,
        wrapFocus: Bool = true,
        singleWindowFill: Bool = true,
        maxWindowsPerColumn: Int = 3
    ) {
        self.gap = gap
        self.outerGap = outerGap
        self.widthPresets = widthPresets
        self.defaultWidth = defaultWidth
        self.wrapFocus = wrapFocus
        self.singleWindowFill = singleWindowFill
        self.maxWindowsPerColumn = maxWindowsPerColumn
    }
}
