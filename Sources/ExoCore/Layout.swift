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

        if let ring = ringLength(settings, stripWidth: stripWidth, room: room) {
            return ringRevealOffset(for: workspace, widths: widths, starts: starts, ring: ring, room: room, settings: settings)
        }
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

    /// A placement for every window in the workspace, at its current scroll offset. `others` are the
    /// full frames of the other displays, which parked windows must stay off.
    public static func placements(
        for workspace: Workspace,
        area: CGRect,
        settings: LayoutSettings,
        minimumWidths: [WindowID: Double] = [:],
        avoiding others: [CGRect] = []
    ) -> [WindowID: Placement] {
        frames(for: workspace, area: area, settings: settings, minimumWidths: minimumWidths).mapValues {
            placement($0, area: area, avoiding: others)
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
        let room = area.width - 2 * gap
        let ring = ringLength(settings, stripWidth: (starts.last ?? 0) + (widths.last ?? 0), room: room)
        let onRing = ring.map { ringStarts(for: workspace, widths: widths, starts: starts, ring: $0, room: room) }
        var frames: [WindowID: CGRect] = [:]
        for (index, column) in workspace.columns.enumerated() {
            let start = onRing?[index] ?? starts[index] - workspace.scrollOffset
            let frame = rounded(CGRect(
                x: area.minX + gap + start,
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

    /// Where a window at `frame` on the strip goes: there, unless it's entirely off the screen, or it
    /// would spill onto another display (`others`, their full frames): macOS doesn't clip windows to a
    /// display. Then it parks at the edge on its side (DESIGN.md §5).
    public static func placement(_ frame: CGRect, area: CGRect, avoiding others: [CGRect] = []) -> Placement {
        let side: Edge
        if frame.maxX <= area.minX {
            side = .left
        } else if frame.minX >= area.maxX {
            side = .right
        } else if others.contains(where: { $0.intersects(frame) }) {
            side = frame.maxX > area.maxX ? .right : .left
        } else {
            return Placement(frame: frame, isParked: false)
        }
        return Placement(frame: parked(frame, at: side, area: area, avoiding: others), isParked: true)
    }

    private enum Edge {
        case left, right

        var opposite: Edge { self == .left ? .right : .left }
    }

    /// `frame` moved off the screen at `side`, leaving a sliver; at the opposite edge if another display
    /// touches that one (OmniWM's SideHiding does the same), or the bottom-right corner if both do.
    private static func parked(_ frame: CGRect, at side: Edge, area: CGRect, avoiding others: [CGRect]) -> CGRect {
        func at(_ side: Edge) -> CGRect {
            var parked = frame
            parked.origin.x = side == .left ? area.minX - frame.width + parkedSliver : area.maxX - parkedSliver
            return parked
        }
        for candidate in [at(side), at(side.opposite)] where !others.contains(where: { $0.intersects(candidate) }) {
            return candidate
        }
        return CGRect(x: area.maxX - parkedSliver, y: area.maxY - parkedSliver, width: frame.width, height: frame.height)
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

    /// Where a window of a hidden workspace waits: its usual size, parked at the right edge of `area`
    /// (the main display's), or the left one if another display touches the right. A window coming
    /// from another display is brought level with `area` first, or it could end up off every display.
    public static func hidden(_ placement: Placement, area: CGRect, avoiding others: [CGRect] = []) -> Placement {
        var frame = placement.frame
        frame.origin.y = min(max(frame.minY, area.minY), max(area.maxY - frame.height, area.minY))
        return Placement(frame: parked(frame, at: .right, area: area, avoiding: others), isParked: true)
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

    // MARK: Circular strip

    /// The length of the ring when the workspace's strip is one (DESIGN.md §3.4), for animations: a
    /// column that crossed the seam glides in from the side it's on now, not across the screen.
    public static func ringLength(
        for workspace: Workspace, area: CGRect, settings: LayoutSettings, minimumWidths: [WindowID: Double] = [:]
    ) -> Double? {
        guard !fillsWorkingArea(workspace, settings) else { return nil }
        let area = area.insetBy(dx: settings.outerGap, dy: settings.outerGap)
        let widths = columnWidths(workspace, areaWidth: area.width, gap: settings.gap, minimumWidths: minimumWidths)
        let stripWidth = (columnStarts(widths, gap: settings.gap).last ?? 0) + (widths.last ?? 0)
        return ringLength(settings, stripWidth: stripWidth, room: area.width - 2 * settings.gap)
    }

    /// How far round the ring goes, the gap from the last column back to the first included, when the
    /// strip is a ring: circular, and wider than the screen. A strip that fits never scrolls.
    private static func ringLength(_ settings: LayoutSettings, stripWidth: Double, room: Double) -> Double? {
        settings.circular && stripWidth > room + 0.5 ? stripWidth + settings.gap : nil
    }

    /// Where a column starts on screen, from the left of the room for columns, when the strip is a
    /// ring at `offset`: the copy of it nearest the middle of the screen. The seam sits opposite,
    /// so the columns after the ones on screen wait on the right, those before them on the left.
    private static func ringStart(_ start: Double, width: Double, offset: Double, ring: Double, room: Double) -> Double {
        let centre = start + width / 2 - offset
        let lowest = room / 2 - ring / 2
        return centre - ring * ((centre - lowest) / ring).rounded(.down) - width / 2
    }

    /// Where every column starts on screen when the strip is a ring at the workspace's offset: at the
    /// copy nearest the middle of the screen, except that the columns just past either edge of the
    /// screen wait on that side, so scrolling on round the ring is as smooth as anywhere else. At the
    /// end of the strip, the first column waits past it, not on the far side. When a single column is
    /// off the screen it can only wait on one side: the side the focus is heading.
    private static func ringStarts(
        for workspace: Workspace, widths: [Double], starts: [Double], ring: Double, room: Double
    ) -> [Double] {
        var placed = widths.indices.map {
            ringStart(starts[$0], width: widths[$0], offset: workspace.scrollOffset, ring: ring, room: room)
        }
        // Left to right on screen, the seam before the first: those off the screen on the left, those
        // on it, those off it on the right.
        let order = placed.indices.sorted { placed[$0] < placed[$1] }
        let offLeft = order.prefix { placed[$0] + widths[$0] <= 0 }.count
        let offRight = order.reversed().prefix { placed[$0] >= room }.count
        guard let first = order.first, let last = order.last, offLeft + offRight < order.count else { return placed }

        if offLeft + offRight == 1 {
            switch heading(workspace, placed: placed, widths: widths, ring: ring) {
            case .right? where offLeft == 1: placed[first] += ring
            case .left? where offRight == 1: placed[last] -= ring
            default: break
            }
        } else if offLeft == 0, offRight > 0 {
            placed[last] -= ring
        } else if offRight == 0, offLeft > 0 {
            placed[first] += ring
        }
        return placed
    }

    /// Which way the focus went, from the column focused before to the selected one, the shortest way
    /// round the ring; nil when it stayed in its column.
    private static func heading(_ workspace: Workspace, placed: [Double], widths: [Double], ring: Double) -> Edge? {
        guard let selected = workspace.selectedColumnIndex,
              let previous = workspace.previousSelection.flatMap(workspace.columnIndex(of:)),
              previous != selected else { return nil }
        let step = (placed[selected] + widths[selected] / 2 - placed[previous] - widths[previous] / 2)
            .remainder(dividingBy: ring)
        return step > 0 ? .right : step < 0 ? .left : nil
    }

    /// The reveal offset on a ring: the selected column shown fully, by scrolling as little as possible
    /// whichever way is shorter round the ring, or centred. No end to stop at. Always between 0 and
    /// the ring's length.
    private static func ringRevealOffset(
        for workspace: Workspace, widths: [Double], starts: [Double], ring: Double, room: Double, settings: LayoutSettings
    ) -> Double {
        var offset = workspace.scrollOffset
        if let selected = workspace.selectedColumnIndex {
            let width = widths[selected]
            var start = ringStart(starts[selected], width: width, offset: offset, ring: ring, room: room)
            // The copy beside the column focused before: going right from the last column, the first
            // comes in on the right, the shortest way round from there, even when it sits exactly
            // halfway round the ring from the middle of the screen.
            if let previous = workspace.previousSelection.flatMap(workspace.columnIndex(of:)), previous != selected {
                let before = ringStart(starts[previous], width: widths[previous], offset: offset, ring: ring, room: room) + widths[previous] / 2
                start = [start - ring, start, start + ring].min { abs($0 + width / 2 - before) < abs($1 + width / 2 - before) } ?? start
            }
            if width >= room {
                // Showing the left edge wins when a column is wider than the screen.
                offset += start
            } else if workspace.isCentered || settings.reveal == .center {
                offset += start + width / 2 - room / 2
            } else if start < 0 {
                offset += start
            } else if start + width > room {
                offset += start + width - room
            }
        }
        let wrapped = offset.truncatingRemainder(dividingBy: ring)
        return wrapped < 0 ? wrapped + ring : wrapped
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
