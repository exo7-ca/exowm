// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics

/// A workspace drawn small for the ⌥W switcher (DESIGN.md §3.13): each tiled window's place on its
/// strip, and the part of the strip on screen, as fractions of the drawing (0 to 1, y down).
public struct Miniature: Equatable, Sendable {
    public struct Tile: Equatable, Sendable {
        public let window: WindowID
        public let frame: CGRect
    }

    public let tiles: [Tile]
    public let viewport: CGRect

    /// One column for the ⌥Tab column switcher (DESIGN.md §3.15): its windows stacked top to bottom,
    /// as tall as their share of the column, the whole column in view.
    public static func of(_ column: Column) -> Miniature {
        let gap = 0.03
        let total = column.windows.map(column.weight(of:)).reduce(0, +)
        let room = 1 - gap * Double(max(column.windows.count - 1, 0))
        var top = 0.0
        let tiles = column.windows.map { window in
            let height = total > 0 ? room * column.weight(of: window) / total : 0
            defer { top += height + gap }
            return Tile(window: window, frame: CGRect(x: 0, y: top, width: 1, height: height))
        }
        return Miniature(tiles: tiles, viewport: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// The workspace laid out on `area` as it would be, but whole: a strip wider than the screen is
    /// shrunk to fit, and the viewport marks what's on screen. A presentation is left out.
    public static func of(
        _ workspace: Workspace, area: CGRect, settings: LayoutSettings, minimumWidths: [WindowID: Double] = [:]
    ) -> Miniature {
        var strip = workspace
        strip.endPresentation()
        let offset = strip.scrollOffset
        strip.scrollOffset = 0
        let frames = Layout.frames(for: strip, area: area, settings: settings, minimumWidths: minimumWidths)
        let stripEnd = (frames.values.map(\.maxX).max() ?? area.minX) + settings.gap + settings.outerGap - area.minX
        let left = min(0, offset)
        let right = max(stripEnd, offset + area.width, area.width)
        let span = right - left
        func scaled(_ rect: CGRect) -> CGRect {
            CGRect(
                x: (rect.minX - area.minX - left) / span, y: (rect.minY - area.minY) / area.height,
                width: rect.width / span, height: rect.height / area.height
            )
        }
        let tiles = frames.map { Tile(window: $0.key, frame: scaled($0.value)) }
            .sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        let viewport = CGRect(x: (offset - left) / span, y: 0, width: area.width / span, height: 1)
        return Miniature(tiles: tiles, viewport: viewport)
    }
}
