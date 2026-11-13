// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// ⌃⌥B (DESIGN.md §3.16): new widths for every column of a workspace, from what's known about each,
/// for the display it's on.
public enum Rebalance {
    /// What's known about a column's width, most specific first.
    public struct Preference: Equatable, Sendable {
        /// A rule's width for one of its windows, as a proportion: used as it is.
        public var rule: Double?
        /// The width in points last chosen for its app with the width keys.
        public var remembered: Double?

        public init(rule: Double? = nil, remembered: Double? = nil) {
            self.rule = rule
            self.remembered = remembered
        }
    }

    /// Each column's new width, as a proportion of `areaWidth` (a display's visible width):
    /// - a rule's width if one says;
    /// - else the width last chosen for its app, in points, taken up to the narrowest preset at
    ///   least as wide, so the same choice suits any display;
    /// - else the default width, taken up through the presets to at least `comfortableWidth`
    ///   points, and to full width if no preset is that wide.
    ///
    /// Columns that together come short of the screen then widen in proportion to fill it.
    public static func widths(
        for workspace: Workspace, areaWidth: Double, settings: LayoutSettings, preferences: [Preference]
    ) -> [Double] {
        let width = areaWidth - 2 * settings.outerGap
        let gap = settings.gap
        func points(_ proportion: Double) -> Double {
            Layout.columnWidth(proportion, areaWidth: width, gap: gap)
        }
        let steps = (settings.widthPresets + [settings.defaultWidth, 1]).filter { $0 > 0 && $0 <= 1 }.sorted()
        /// The narrowest of `steps` at least `proportion` and at least `minimum` points wide.
        func atLeast(_ proportion: Double, points minimum: Double) -> Double {
            steps.first { $0 >= proportion - 0.0001 && points($0) >= minimum - 0.5 } ?? 1
        }

        var proportions = workspace.columns.indices.map { index -> Double in
            let preference = index < preferences.count ? preferences[index] : Preference()
            if let rule = preference.rule { return rule }
            if let remembered = preference.remembered {
                return atLeast(0, points: remembered)
            }
            return atLeast(settings.defaultWidth, points: settings.comfortableWidth)
        }
        let total = proportions.reduce(0, +)
        if total > 0, total < 0.999 {
            proportions = proportions.map { $0 / total }
        }
        return proportions.map { min(($0 * 10000).rounded() / 10000, 1) }
    }
}
