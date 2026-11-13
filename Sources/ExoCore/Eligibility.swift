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
        case notNormalLevel = "not on the normal level"
        case notAWindow = "not a window"
        case minimized
        case fullscreen = "native fullscreen"
        case backgroundApp = "background app"
        case notOnScreen = "not on screen"
        case notStandard = "not a standard window"
        case dialogLike = "no full screen or minimize, like a dialog"
        case notResizable = "not resizable"
        case rule = "a rule"
        case chosen = "floated with ⌥T"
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
    /// The checks of DESIGN.md §3.6, in order. Windows off the normal level (always-on-top, desktop,
    /// menu bar) and windows of apps without a Dock icon are ignored rather than floated, because
    /// floating windows get parked with their workspace. So are windows that aren't on screen: an
    /// app can make a window it never shows, which would be an empty column.
    public static func classify(_ window: WindowSnapshot) -> WindowDisposition {
        if let level = window.level, level != 0 { return .ignore(.notNormalLevel) }
        guard window.role == "AXWindow" else { return .ignore(.notAWindow) }
        if window.isMinimized { return .ignore(.minimized) }
        if window.isFullscreen { return .ignore(.fullscreen) }
        guard window.appIsRegular else { return .ignore(.backgroundApp) }
        guard window.isOnScreen else { return .ignore(.notOnScreen) }
        // Some apps describe their windows the wrong way round: JetBrains IDEs call their main
        // windows dialogs, and their dialogs standard windows. What a window can do settles it: main
        // windows go full screen, dialogs neither go full screen nor minimize.
        let isMainWindowCalledADialog = window.subrole == "AXDialog" && window.canGoFullscreen
        guard window.subrole == "AXStandardWindow" || isMainWindowCalledADialog else { return .float(.notStandard) }
        if !window.canGoFullscreen, !window.canMinimize { return .float(.dialogLike) }
        guard window.isResizable else { return .float(.notResizable) }
        return .tile
    }

    /// The same, with config rules applied: `float = true` floats a window that would tile, and
    /// `float = false` tiles one that would float. Ignored windows stay ignored.
    public static func classify(_ window: WindowSnapshot, rules: [WindowRule]) -> WindowDisposition {
        let disposition = classify(window)
        guard let float = rules.effects(for: window).float else { return disposition }
        switch disposition {
        case .tile where float: return .float(.rule)
        case .float where !float: return .tile
        default: return disposition
        }
    }
}
