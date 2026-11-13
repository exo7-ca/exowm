// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// How the strip scrolls to show the focused column (DESIGN.md §3.4).
public enum RevealMode: String, Sendable {
    /// Scroll as little as possible.
    case minimal
    /// Put the focused column in the middle, as far as the ends of the strip allow.
    case center
}

/// The `[layout]` options of config.toml (DESIGN.md §6.8), with their defaults.
public struct LayoutSettings: Equatable, Sendable {
    /// Space between columns, and between the columns and the screen edges.
    public var gap: Double
    /// Extra margin between the screen edges and the strip.
    public var outerGap: Double
    /// Column widths to cycle through, as proportions of the working width.
    public var widthPresets: [Double]
    public var defaultWidth: Double
    public var reveal: RevealMode
    /// Focusing past the last column goes to the first one, and back.
    public var wrapFocus: Bool
    /// A strip wider than the screen is a ring: past the last column comes the first, and scrolling
    /// never runs into an end (DESIGN.md §3.4). Focus always wraps then.
    public var circular: Bool
    /// The narrowest a column at the default width gets when rebalancing (⌃⌥B), in points
    /// (DESIGN.md §3.16).
    public var comfortableWidth: Double
    /// A workspace holding a single window shows it over the whole working area.
    public var singleWindowFill: Bool
    /// The most windows a column can stack (DESIGN.md D7).
    public var maxWindowsPerColumn: Int
    /// How wide the window shown alone in presentation mode is, as a proportion of the working width.
    public var presentationWidth: Double

    public init(
        gap: Double = 16,
        outerGap: Double = 0,
        widthPresets: [Double] = [1.0 / 3, 1.0 / 2, 2.0 / 3],
        defaultWidth: Double = 1.0 / 2,
        reveal: RevealMode = .minimal,
        wrapFocus: Bool = true,
        circular: Bool = true,
        comfortableWidth: Double = 1200,
        singleWindowFill: Bool = true,
        maxWindowsPerColumn: Int = 3,
        presentationWidth: Double = 2.0 / 3
    ) {
        self.gap = gap
        self.outerGap = outerGap
        self.widthPresets = widthPresets
        self.defaultWidth = defaultWidth
        self.reveal = reveal
        self.wrapFocus = wrapFocus
        self.circular = circular
        self.comfortableWidth = comfortableWidth
        self.singleWindowFill = singleWindowFill
        self.maxWindowsPerColumn = maxWindowsPerColumn
        self.presentationWidth = presentationWidth
    }
}
