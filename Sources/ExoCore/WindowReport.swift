// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics
import Foundation

/// A plain-text table of windows and what exowm would do with each, for the log and windows.txt.
public enum WindowReport {
    public struct Counts: Sendable, Equatable {
        public var tile: Int
        public var float: Int
        public var ignore: Int

        public init(tile: Int = 0, float: Int = 0, ignore: Int = 0) {
            self.tile = tile
            self.float = float
            self.ignore = ignore
        }

        public var total: Int { tile + float + ignore }
    }

    public static func counts(_ windows: [WindowSnapshot], rules: [WindowRule] = []) -> Counts {
        var counts = Counts()
        for window in windows {
            switch Eligibility.classify(window, rules: rules) {
            case .tile: counts.tile += 1
            case .float: counts.float += 1
            case .ignore: counts.ignore += 1
            }
        }
        return counts
    }

    /// Tiled windows first, then floating, then ignored; by app name within each group.
    public static func render(
        _ windows: [WindowSnapshot],
        rules: [WindowRule] = [],
        at date: Date,
        elapsedMilliseconds: Int
    ) -> String {
        let rows = windows
            .map { (window: $0, disposition: Eligibility.classify($0, rules: rules)) }
            .sorted {
                (rank($0.disposition), $0.window.appName, $0.window.windowID)
                    < (rank($1.disposition), $1.window.appName, $1.window.windowID)
            }
        let counts = counts(windows, rules: rules)
        // Never truncated, so it can be copied into a rule's bundle_id.
        let bundleWidth = rows.map { bundleID(of: $0.window).count }.reduce("BUNDLE ID".count, max) + 2
        var lines = [
            "exowm window list, \(date.formatted(.iso8601)): \(counts.total) windows "
                + "(\(counts.tile) tile, \(counts.float) float, \(counts.ignore) ignore), read in \(elapsedMilliseconds) ms",
            column("WHAT", 30) + column("ID", 8) + column("APP", 20) + column("BUNDLE ID", bundleWidth)
                + column("TITLE", 42) + "FRAME",
        ]
        for row in rows {
            lines.append(
                column(row.disposition.label, 30) + column(String(row.window.windowID), 8)
                    + column(row.window.appName, 20) + column(bundleID(of: row.window), bundleWidth)
                    + column(row.window.title, 42) + describe(row.window.frame)
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func bundleID(of window: WindowSnapshot) -> String {
        window.bundleID ?? "-"
    }

    private static func rank(_ disposition: WindowDisposition) -> Int {
        switch disposition {
        case .tile: 0
        case .float: 1
        case .ignore: 2
        }
    }

    /// Pads or truncates to `width`, always leaving at least one trailing space.
    private static func column(_ text: String, _ width: Int) -> String {
        let fitted = text.count < width ? text : String(text.prefix(width - 2)) + "…"
        return fitted.padding(toLength: width, withPad: " ", startingAt: 0)
    }

    private static func describe(_ frame: CGRect) -> String {
        "\(Int(frame.minX.rounded())),\(Int(frame.minY.rounded())) "
            + "\(Int(frame.width.rounded()))×\(Int(frame.height.rounded()))"
    }
}
