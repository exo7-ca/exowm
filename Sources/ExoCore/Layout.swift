// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import CoreGraphics

/// Where a window should be.
public struct Placement: Equatable, Sendable {
    public var frame: CGRect
    /// Outside the viewport: moved off-screen, leaving a 1-pt sliver at the screen edge.
    public var isParked: Bool

    public init(frame: CGRect, isParked: Bool) {
        self.frame = frame
        self.isParked = isParked
    }
}

/// The layout maths of DESIGN.md §5. `area` is the display's visible frame in global,
/// top-left-origin coordinates; outer gaps are applied here. `minimumWidths` holds the widths
/// windows refused to go below: a column is never narrower than its windows (DESIGN.md D11).
public enum Layout {
    /// How much of a parked window stays on screen: macOS won't keep a window fully off-screen.
    public static let parkedSliver: Double = 1

    /// `width(p) = p·(W − g) − g`: n columns of 1/n fill the screen exactly, gaps included.
    public static func columnWidth(_ proportion: Double, areaWidth: Double, gap: Double) -> Double {
        min(max(proportion * (areaWidth - gap) - gap, 1), areaWidth - 2 * gap)
    }

    /// The scroll offset that shows the selected column fully, never leaving empty space past either
    /// end of the strip. `.minimal` moves as little as possible; `.center` centres the column. A column
    /// centred on request (⌥C) sits in the middle even if that leaves empty space (DESIGN.md §3.12).
    public static func revealOffset(
        for workspace: Workspace,
        area: CGRect,
        settings: LayoutSettings,
        minimumWidths: [WindowID: Double] = [:]
    ) -> Double {
        if fillsWorkingArea(workspace, settings) { return 0 }
        let area = area.insetBy(dx: settings.outerGap, dy: settings.outerGap)
        let gap = settings.gap
        let room = area.width - 2 * gap
        let widths = columnWidths(workspace, areaWidth: area.width, gap: gap, minimumWidths: minimumWidths)
        let starts = columnStarts(widths, gap: gap)
        let stripWidth = (starts.last ?? 0) + (widths.last ?? 0)

        let maxOffset = max(stripWidth - room, 0)
        var offset = min(max(workspace.scrollOffset, 0), maxOffset)
        if let selected = workspace.selectedColumnIndex {
            if workspace.isCentered {
                // Showing the left edge still wins when the column is wider than the screen.
                return min(starts[selected] + widths[selected] / 2 - room / 2, starts[selected])
            }
            switch settings.reveal {
            case .minimal:
                offset = max(offset, starts[selected] + widths[selected] - room)
            case .center:
                offset = min(max(starts[selected] + widths[selected] / 2 - room / 2, 0), maxOffset)
            }
            // Showing the left edge wins when a column is wider than the screen.
            offset = min(offset, starts[selected])
        }
        return offset
    }

    /// A placement for every window in the workspace, at its current scroll offset.
    public static func placements(
        for workspace: Workspace,
        area: CGRect,
        settings: LayoutSettings,
        minimumWidths: [WindowID: Double] = [:]
    ) -> [WindowID: Placement] {
        frames(for: workspace, area: area, settings: settings, minimumWidths: minimumWidths).mapValues {
            placement($0, area: area)
        }
    }

    /// Where every window of the workspace sits on the strip at its current scroll offset, before
    /// parking: windows of columns outside the screen lie beyond its edges. Animations move windows
    /// along the strip (DESIGN.md §6.6).
    public static func frames(
        for workspace: Workspace,
        area: CGRect,
        settings: LayoutSettings,
        minimumWidths: [WindowID: Double] = [:]
    ) -> [WindowID: CGRect] {
        var frames = stripFrames(for: workspace, area: area, settings: settings, minimumWidths: minimumWidths)
        if let presented = workspace.presented {
            present(presented, in: workspace, frames: &frames, screen: area, settings: settings, minimumWidths: minimumWidths)
        }
        return frames
    }

    /// Presentation mode (DESIGN.md §3.12): the presented window alone in the middle, full height;
    /// every other window pushed off the screen on its side of it, where it parks.
    private static func present(
        _ presented: WindowID,
        in workspace: Workspace,
        frames: inout [WindowID: CGRect],
        screen: CGRect,
        settings: LayoutSettings,
        minimumWidths: [WindowID: Double]
    ) {
        guard let presentedColumn = workspace.columnIndex(of: presented) else { return }
        for (index, column) in workspace.columns.enumerated() {
            for window in column.windows where window != presented {
                guard var frame = frames[window] else { continue }
                frame.origin.x = index < presentedColumn
                    ? min(frame.minX, screen.minX - frame.width)
                    : max(frame.minX, screen.maxX)
                frames[window] = frame
            }
        }
        let area = screen.insetBy(dx: settings.outerGap, dy: settings.outerGap)
        let gap = settings.gap
        let width = max(columnWidth(settings.presentationWidth, areaWidth: area.width, gap: gap), minimumWidths[presented] ?? 0)
        frames[presented] = rounded(CGRect(
            x: area.midX - width / 2, y: area.minY + gap, width: width, height: area.height - 2 * gap
        ))
    }

    private static func stripFrames(
        for workspace: Workspace,
        area: CGRect,
        settings: LayoutSettings,
        minimumWidths: [WindowID: Double]
    ) -> [WindowID: CGRect] {
        let area = area.insetBy(dx: settings.outerGap, dy: settings.outerGap)
        let gap = settings.gap

        if fillsWorkingArea(workspace, settings), let window = workspace.columns.first?.windows.first {
            return [window: rounded(area.insetBy(dx: gap, dy: gap))]
        }

        let widths = columnWidths(workspace, areaWidth: area.width, gap: gap, minimumWidths: minimumWidths)
        let starts = columnStarts(widths, gap: gap)
        var frames: [WindowID: CGRect] = [:]
        for (index, column) in workspace.columns.enumerated() {
            let frame = rounded(CGRect(
                x: area.minX + gap + starts[index] - workspace.scrollOffset,
                y: area.minY + gap,
                width: widths[index],
                height: area.height - 2 * gap
            ))
            for (window, windowFrame) in stack(column, in: frame, gap: gap) {
                frames[window] = windowFrame
            }
        }
        return frames
    }

    /// Where a window at `frame` on the strip goes: there, unless it's entirely off the screen, in
    /// which case it's parked at the nearest edge.
    public static func placement(_ frame: CGRect, area: CGRect) -> Placement {
        var parked = frame
        if frame.maxX <= area.minX {
            parked.origin.x = area.minX - frame.width + parkedSliver
        } else if frame.minX >= area.maxX {
            parked.origin.x = area.maxX - parkedSliver
        } else {
            return Placement(frame: frame, isParked: false)
        }
        return Placement(frame: parked, isParked: true)
    }

    /// Splits a column top to bottom: the height left after the gaps between windows is shared out
    /// by weight. Edges are rounded rather than heights, so the gaps stay exact.
    private static func stack(_ column: Column, in frame: CGRect, gap: Double) -> [(WindowID, CGRect)] {
        let count = Double(column.windows.count)
        let available = frame.height - (count - 1) * gap
        let total = column.windows.reduce(0) { $0 + column.weight(of: $1) }
        var top = frame.minY
        return column.windows.map { window in
            let height = available * column.weight(of: window) / total
            defer { top += height + gap }
            let roundedTop = top.rounded()
            return (window, CGRect(x: frame.minX, y: roundedTop, width: frame.width, height: (top + height).rounded() - roundedTop))
        }
    }

    /// Where a window of a hidden workspace waits: its usual size, parked at the right edge of the screen.
    public static func hidden(_ placement: Placement, area: CGRect) -> Placement {
        var frame = placement.frame
        frame.origin.x = area.maxX - parkedSliver
        return Placement(frame: frame, isParked: true)
    }

    private static func fillsWorkingArea(_ workspace: Workspace, _ settings: LayoutSettings) -> Bool {
        settings.singleWindowFill && workspace.columns.count == 1 && workspace.columns[0].windows.count == 1
    }

    private static func columnWidths(
        _ workspace: Workspace,
        areaWidth: Double,
        gap: Double,
        minimumWidths: [WindowID: Double]
    ) -> [Double] {
        workspace.columns.map { column in
            column.windows.reduce(columnWidth(column.width, areaWidth: areaWidth, gap: gap)) { width, window in
                max(width, minimumWidths[window] ?? 0)
            }
        }
    }

    /// Each column's left edge in strip coordinates: 0, then previous start + width + gap.
    private static func columnStarts(_ widths: [Double], gap: Double) -> [Double] {
        var starts: [Double] = []
        var next = 0.0
        for width in widths {
            starts.append(next)
            next += width + gap
        }
        return starts
    }

    private static func rounded(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX.rounded(),
            y: rect.minY.rounded(),
            width: rect.width.rounded(),
            height: rect.height.rounded()
        )
    }
}
