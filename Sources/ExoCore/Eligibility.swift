// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

/// What exowm does with a window (DESIGN.md §3.6).
public enum WindowDisposition: Sendable, Equatable {
    /// Placed in the strip.
    case tile
    /// Tracked with its workspace, but never placed.
    case float(Reason)
    /// Left alone entirely.
    case ignore(Reason)

    public enum Reason: String, Sendable {
        case notAWindow = "not a window"
        case minimized
        case fullscreen = "native fullscreen"
        case backgroundApp = "background app"
        case notStandard = "not a standard window"
        case notResizable = "not resizable"
    }

    public var label: String {
        switch self {
        case .tile: "tile"
        case let .float(reason): "float: \(reason.rawValue)"
        case let .ignore(reason): "ignore: \(reason.rawValue)"
        }
    }
}

public enum Eligibility {
    /// Tiled when the window has role `AXWindow` and subrole `AXStandardWindow`, is resizable,
    /// isn't minimized or in native fullscreen, and belongs to a regular app. Rules (M3) will refine this.
    /// Apps without a Dock icon (Notification Centre, menu-bar utilities, other window managers' overlays)
    /// are ignored rather than floated: floating windows get parked with their workspace.
    public static func classify(_ window: WindowSnapshot) -> WindowDisposition {
        guard window.role == "AXWindow" else { return .ignore(.notAWindow) }
        if window.isMinimized { return .ignore(.minimized) }
        if window.isFullscreen { return .ignore(.fullscreen) }
        guard window.appIsRegular else { return .ignore(.backgroundApp) }
        guard window.subrole == "AXStandardWindow" else { return .float(.notStandard) }
        guard window.isResizable else { return .float(.notResizable) }
        return .tile
    }
}
